// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import UIKit

/// Pure CPU H.264 decode and encode. No VideoToolbox or GPU sessions.
/// Compressed input is locked, codec state is serial, callbacks are main-thread.
final class H6VideoTranscoder {
    private let queue = DispatchQueue(label: "H6Link.video.software", qos: .userInitiated)
    private let inputLock = NSLock()
    private let outputSlots = DispatchSemaphore(value: 3)
    private let previewSlots = DispatchSemaphore(value: 1)
    private var previewEnabled = false
    private var lastPreview = 0.0
    var onPreview: ((UIImage) -> Void)?
    private var inputs = [Data]()
    private var inputBytes = 0
    private var pumping = false
    private var inputClosed = false
    private var inputGaps = 0
    private var inputCount = 0
    private var inputDropped = 0
    private var observedGap = 0
    private var active = true
    private var background = false
    private var codec: OpaquePointer?
    private var sps: Data?
    private var pps: Data?
    private var waitingForIDR = true
    private var encodingScheduled = false
    private var imagePending = false
    // While the car has paused its video port the decoder keeps following the stream but
    // newly decoded pictures are not encoded, which is the expensive half of the work.
    private var mediaPaused = false
    // Thermal pacing: an upper bound on how often a picture is encoded. Zero follows fps.
    private var frameCap = 0
    private var encodeRate: Int { frameCap > 0 ? min(Int(fps), frameCap) : Int(fps) }
    private var lastEncoded = 0.0
    private var nextStatistics = 0.0
    private var coalesced = 0
    private var frames = 0
    private var keyframeEpoch = 0
    private var recoveryRequested = false
    private var inputDescription = ""
    private var outputDescription = ""
    private var reportedFormat = ""
    var onVideo: ((Data) -> Void)?
    var onLog: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var onRecovery: (() -> Void)?
    var onStatistics: ((Int, Int, Int) -> Void)?
    var onState: ((String) -> Void)?
    var onFormat: ((String) -> Void)?
    private let fps = Int32(H6Settings.integer("H6FPS"))
    private let crf = Int32(H6Settings.integer("H6CRF"))
    private let mbps = Int32(H6Settings.integer("H6Mbps"))
    private let localDisplay: Bool
    init(localDisplay: Bool = false) { self.localDisplay = localDisplay }
    deinit { if let codec { h6SoftVideoDestroy(codec) } }

    func append(_ unit: Data) {
        inputLock.lock()
        guard !inputClosed else { inputLock.unlock(); return }
        inputCount += 1
        guard !unit.isEmpty, unit.count <= 2 * 1024 * 1024 else {
            inputClosed = true; inputs.removeAll(); inputBytes = 0
            inputLock.unlock()
            queue.async { self.fail("视频输入长度无效") }; return
        }
        if inputs.count >= 64 || inputBytes + unit.count > 8 * 1024 * 1024 {
            inputDropped += inputs.count; inputs.removeAll(); inputBytes = 0; inputGaps += 1
        }
        inputs.append(unit); inputBytes += unit.count
        let schedule = !pumping; pumping = true
        inputLock.unlock()
        if schedule { queue.async { self.drainInput() } }
    }
    func stop() {
        inputLock.lock(); inputClosed = true; inputs.removeAll(); inputBytes = 0; inputLock.unlock()
        queue.async {
            self.active = false; self.imagePending = false
            if let codec = self.codec { h6SoftVideoDestroy(codec); self.codec = nil }
        }
    }
    func setPreviewEnabled(_ value: Bool) {
        queue.async {
            self.previewEnabled = value
            if value, self.localDisplay { self.imagePending = true; self.scheduleEncode() }
            if value { self.publishPreview(force: true) }
        }
    }
    func setFrameCap(_ value: Int) {
        queue.async {
            guard self.frameCap != value else { return }
            self.frameCap = value
            self.log("视频编码帧率上限 \(self.encodeRate) fps")
        }
    }
    func setMediaPaused(_ value: Bool) {
        queue.async {
            guard self.active else { return }
            let changed = self.mediaPaused != value
            self.mediaPaused = value
            guard changed else { return }
            self.log(value ? "车机暂停期间只解码不编码，降低功耗" : "恢复视频编码")
            guard !value, self.imagePending else { return }
            self.scheduleEncode()
        }
    }
    // The single delivery slot prevents preview images accumulating on the UI queue.
    private func publishPreview(force: Bool = false) {
        guard active, previewEnabled, !background, let codec else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastPreview >= (localDisplay ? 1.0 / Double(encodeRate) : 0.1) else { return }
        guard previewSlots.wait(timeout: .now()) == .success else { return }
        let slots = previewSlots
        var rgba = Data(count: 1280 * 720 * 4)
        let capacity = rgba.count
        let copied = rgba.withUnsafeMutableBytes {
            h6SoftVideoCopyPreview(codec, $0.bindMemory(to: UInt8.self).baseAddress, capacity)
        }
        guard copied == 1,
              let provider = CGDataProvider(data: rgba as CFData),
              let image = CGImage(width: 1280, height: 720, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 1280 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { slots.signal(); return }
        lastPreview = now
        let preview = UIImage(cgImage: image), callback = onPreview
        DispatchQueue.main.async { defer { slots.signal() }; callback?(preview) }
    }
    func setBackground(_ value: Bool) {
        queue.async {
            guard self.active else { return }
            let changed = self.background != value; self.background = value
            guard changed else { return }
            self.log(value ? "进入后台，继续使用纯软件视频转换" : "返回前台，保留纯软件视频会话")
            if !value, self.localDisplay { self.imagePending = true; self.scheduleEncode() }
            if !value { self.publishPreview(force: true) }
            if !value, self.waitingForIDR, self.frames > 0 { self.waitForKeyframe() }
        }
    }
    private func waitForKeyframe() {
        keyframeEpoch += 1; let epoch = keyframeEpoch
        queue.asyncAfter(deadline: .now() + 2) {
            guard self.active, self.keyframeEpoch == epoch, self.waitingForIDR else { return }
            guard !self.background else { self.state("后台等待关键帧"); return }
            guard !self.recoveryRequested else { return }; self.recoveryRequested = true
            let callback = self.onRecovery
            DispatchQueue.main.async { callback?() }
        }
    }
    private func drainInput() {
        inputLock.lock()
        guard !inputClosed, !inputs.isEmpty else { pumping = false; inputLock.unlock(); return }
        let unit = inputs.removeFirst(), gap = inputGaps
        inputBytes -= unit.count; inputLock.unlock()
        guard active else { return }
        if gap != observedGap {
            observedGap = gap; waitingForIDR = true; imagePending = false
            if let codec { h6SoftVideoReset(codec) }
            log("视频输入突发，清理积压并等待新关键帧"); waitForKeyframe()
        }
        autoreleasepool {
            do { try convert(unit) }
            catch { fail(error.localizedDescription) }
        }
        statistics()
        if active { queue.async { self.drainInput() } }
    }
    private func convert(_ unit: Data) throws {
        let nals = try AnnexB.units(in: unit)
        var picture = [Data](), keyframe = false, changed = false
        for nal in nals {
            guard let byte = nal.first, byte & 128 == 0 else { throw ConfigurationError("视频 NAL 无效") }
            switch byte & 31 {
            case 7, 8:
                guard nal.count >= 2, nal.count <= 4096 else { throw ConfigurationError("视频参数长度无效") }
                if byte & 31 == 7 { if sps != nal { sps = nal; changed = true } }
                else if pps != nal { pps = nal; changed = true }
            case 1, 5: picture.append(nal); keyframe = keyframe || byte & 31 == 5
            default: break
            }
        }
        if changed {
            waitingForIDR = true; imagePending = false
            if let codec { h6SoftVideoReset(codec) }
        }
        guard !picture.isEmpty, let sps, let pps else { return }
        if waitingForIDR && !keyframe {
            inputLock.lock(); inputDropped += 1; inputLock.unlock(); return
        }
        if codec == nil {
            codec = h6SoftVideoCreate()
            guard codec != nil else { throw ConfigurationError("纯软件 H.264 解码器初始化失败") }
            guard h6SoftVideoConfigure(codec, fps, crf, mbps) == 1 else { throw ConfigurationError("视频参数无效") }
            log(localDisplay ? "本机显示已启用，只解码与缩放，最高 \(fps) fps" : "纯软件视频转换已启用，FFmpeg H.264 解码与 x264 Baseline 3.1 全关键帧编码，最高 \(fps) fps，CRF\(crf)，VBV \(mbps) Mbps")
        }
        guard let codec else { return }
        var bytes = Data()
        for nal in (keyframe ? [sps, pps] : []) + picture {
            bytes.append(contentsOf: [0, 0, 0, 1]); bytes.append(nal)
        }
        let result = bytes.withUnsafeBytes { h6SoftVideoDecode(codec, $0.bindMemory(to: UInt8.self).baseAddress, bytes.count) }
        guard result >= 0 else {
            let detail = h6SoftVideoError(codec, result).map { String(cString: $0) } ?? ""
            throw ConfigurationError("纯软件视频解码失败，错误 \(result)，\(detail)")
        }
        guard result > 0 else { return }
        if let pointer = h6SoftVideoInputInfo(codec) {
            let detail = String(cString: pointer)
            if detail != inputDescription {
                inputDescription = detail
                log("软件视频输入 \(detail)，\(localDisplay ? "本机显示" : "输出 limited-range Baseline 3.1")")
            }
        }
        if waitingForIDR {
            waitingForIDR = false; recoveryRequested = false
            log("纯软件视频关键帧已解码，输入 \(h6SoftVideoWidth(codec))×\(h6SoftVideoHeight(codec))")
            state("纯软件视频正在输出")
        }
        if imagePending { coalesced += 1 }; imagePending = true
        guard !mediaPaused else { return }
        scheduleEncode()
    }
    // One encode at a time, paced to the negotiated output rate.
    private func scheduleEncode() {
        guard !encodingScheduled else { return }
        if localDisplay && (!previewEnabled || background) { return }
        encodingScheduled = true
        let delay = max(0, lastEncoded + 1.0 / Double(encodeRate) - ProcessInfo.processInfo.systemUptime)
        queue.asyncAfter(deadline: .now() + delay) {
            self.encodingScheduled = false
            guard self.active, self.imagePending, !self.mediaPaused, let codec = self.codec else { return }
            if self.localDisplay && (!self.previewEnabled || self.background) { return }
            self.imagePending = false
            autoreleasepool {
                if self.localDisplay {
                    let result = h6SoftVideoPrepareDisplay(codec)
                    guard result >= 0 else { self.fail("本机画面准备失败，错误 \(result)"); return }
                    guard result == 1 else { return }
                    let format = "视频输入 \(self.inputDescription)\n本机显示 1280×720 HD · 最高 \(self.encodeRate) fps"
                    if format != self.reportedFormat {
                        self.reportedFormat = format
                        let callback = self.onFormat
                        DispatchQueue.main.async { callback?(format) }
                    }
                    self.lastEncoded = ProcessInfo.processInfo.systemUptime; self.frames += 1
                    self.publishPreview(force: true)
                    return
                }
                var pointer: UnsafePointer<UInt8>?, count = 0
                let result = h6SoftVideoEncode(codec, &pointer, &count)
                guard result >= 0 else {
                    let detail = h6SoftVideoError(codec, result).map { String(cString: $0) } ?? ""
                    self.fail("纯软件视频编码失败，错误 \(result)，\(detail)"); return
                }
                guard result > 0, let pointer, count > 0, count <= 2 * 1024 * 1024 else { return }
                let output = String(cString: h6SoftVideoOutputInfo(codec))
                if output != self.outputDescription {
                    self.outputDescription = output
                    self.log("视频编码参数 \(output)")
                }
                let format = "视频输入 \(self.inputDescription)\n视频输出 \(output)"
                if format != self.reportedFormat {
                    self.reportedFormat = format
                    let callback = self.onFormat
                    DispatchQueue.main.async { callback?(format) }
                }
                let data = Data(bytes: pointer, count: count)
                self.lastEncoded = ProcessInfo.processInfo.systemUptime; self.frames += 1
                guard self.outputSlots.wait(timeout: .now()) == .success else { self.coalesced += 1; return }
                let callback = self.onVideo, slots = self.outputSlots
                DispatchQueue.main.async { defer { slots.signal() }; callback?(data) }
                self.publishPreview()
            }
        }
    }
    private func statistics() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextStatistics else { return }; nextStatistics = now + 1
        inputLock.lock(); let received = inputCount, dropped = inputDropped; inputLock.unlock()
        let callback = onStatistics, skipped = coalesced
        DispatchQueue.main.async { callback?(received, dropped, skipped) }
    }
    private func log(_ message: String) {
        let callback = onLog; DispatchQueue.main.async { callback?(message) }
    }
    private func state(_ message: String) {
        let callback = onState; DispatchQueue.main.async { callback?(message) }
    }
    private func fail(_ message: String) {
        guard active else { return }; active = false
        inputLock.lock(); inputClosed = true; inputs.removeAll(); inputBytes = 0; inputLock.unlock()
        if let codec { h6SoftVideoDestroy(codec); self.codec = nil }
        let callback = onFailure; DispatchQueue.main.async { callback?(message) }
    }
}
