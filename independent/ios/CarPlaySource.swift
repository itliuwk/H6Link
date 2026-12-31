// SPDX-License-Identifier: GPL-3.0-or-later
// H6Link adapter for the pinned GPL tds-car-kit receiver. No CarMode runtime.
import Foundation
import UIKit
import AVFoundation
import Darwin

@objc(H6CarPlaySource)
final class H6CarPlaySource: NSObject, H6ProjectionSource {
    private let receiver = NativeReceiver()
    private let probe = SameDeviceProbe()
    private var identity: AccessoryIdentity?
    private var configuration: ReceiverConfiguration?
    private var lines = [String]()
    private var video = [Data]()
    private var audio = [Data]()
    private var active = false
    private var generation = UUID()
    private var videoBytes = 0
    private var audioBytes = 0
    private var receivedVideo = 0
    private var convertedVideo = 0
    private var discardedInput = 0
    private var skippedImages = 0
    private var recoveryAttempts = 0
    private var transcoder: H6VideoTranscoder?
    private var receivedAudio = 0
    private var dropped = 0
    private var touches = 0
    private var began = ProcessInfo.processInfo.systemUptime
    private let audioSlots = DispatchSemaphore(value: 12)
    private var status = "等待填写当前 Wi-Fi 名称与密码"
    private var touching = false
    private enum TouchOwner { case none, car, preview }
    private var touchOwner: TouchOwner = .none
    private var touchX: UInt16 = 0, touchY: UInt16 = 0
    private var previewEnabled = false
    private var previewHasFrame = false
    private var releaseWork: DispatchWorkItem?
    private let keepAlive = H6SilentKeepAlive()
    @objc var onPreview: ((UIImage) -> Void)?
    @objc var previewControlReady: Bool { active && !background && previewEnabled && previewHasFrame && transcoder != nil }
    @objc func setPreviewEnabled(_ enabled: Bool) {
        guard previewEnabled != enabled else { return }
        previewEnabled = enabled
        if !enabled { cancelPreviewTouch() }
        transcoder?.setPreviewEnabled(enabled)
    }
    private func releaseTouch() {
        releaseWork?.cancel(); releaseWork = nil
        if touching { receiver.touch(x: touchX, y: touchY, down: false); touches += 1 }
        touching = false; touchOwner = .none
    }
    private func sendTouch(x: UInt32, y: UInt32, down: Bool) {
        touchX = UInt16(min(x, 1279)); touchY = UInt16(min(y, 719))
        touching = down; touches += 1
        receiver.touch(x: touchX, y: touchY, down: down)
        if !down { touchOwner = .none }
    }
    @objc func cancelPreviewTouch() {
        if touchOwner == .preview { releaseTouch() }
    }
    @objc(previewTouchAction:x:y:)
    func previewTouchAction(_ action: UInt32, x: UInt32, y: UInt32) -> Bool {
        if action == 3 { cancelPreviewTouch(); return true }
        guard previewControlReady else { cancelPreviewTouch(); return false }
        if action == 0 {
            guard touchOwner != .car else { return false }
            cancelPreviewTouch(); touchOwner = .preview
        } else {
            guard touchOwner == .preview, action == 1 || action == 2 else { return false }
        }
        sendTouch(x: x, y: y, down: action != 1)
        return true
    }
    private var background = false
    private var resumeSessionNeeded = false
    private var videoState = "等待视频"
    private var videoFormat = "等待视频格式"

    override init() {
        super.init()
        do {
            guard let path = Bundle.main.resourceURL?.appendingPathComponent("Identity") else {
                throw ConfigurationError("认证资源路径不可用")
            }
            identity = try AccessoryIdentity(
                certificateChain: Data(contentsOf: path.appendingPathComponent("certificate.p7b")),
                leafCertificate: Data(contentsOf: path.appendingPathComponent("leaf.cer")),
                privateKeyX963: Data(contentsOf: path.appendingPathComponent("private.x963")))
        } catch { status = "认证资源加载失败，请使用完整本地构建包"; log("身份检查失败，未启动会话") }
        NotificationCenter.default.addObserver(self, selector: #selector(thermalChanged),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        applyThermal(ProcessInfo.processInfo.thermalState)
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    // Thermal pressure is handled by pacing only: CRF and VBV stay as configured, so the
    // car never sees a re-negotiated encoder mid-session.
    @objc private func thermalChanged() {
        DispatchQueue.main.async { self.applyThermal(ProcessInfo.processInfo.thermalState) }
    }
    private func applyThermal(_ state: ProcessInfo.ThermalState) {
        let cap: UInt32
        switch state {
        case .serious: cap = 15
        case .critical: cap = 10
        default: cap = 0
        }
        guard cap != thermalCap else { return }
        thermalCap = cap
        transcoder?.setFrameCap(cap > 0 ? Int(cap) : 0)
        if cap == 0 { log("温度恢复正常，视频帧率上限回到 \(outputFPS) fps") }
        else { log("设备温度\(state == .critical ? "严重" : "偏高")，视频帧率上限降到 \(min(outputFPS, cap)) fps") }
    }
    var ready: Bool { identity != nil && configuration != nil }
    var name: String { "独立 CarPlay 接收" }
    var detail: String {
        "\(status)\n视频状态 \(videoState)\n\(videoFormat)\n输入视频 \(receivedVideo) 包 · 转码 \(convertedVideo) 帧\n输入丢弃 \(discardedInput) 包 · 图像合并 \(skippedImages) 帧 · 自动恢复 \(recoveryAttempts)/2\nPCM \(receivedAudio) 包 · 输出丢弃 \(dropped) 包\n触控回传 \(touches) 条\n" + lines.joined(separator: "\n")
    }
    private var outputFPS: UInt32 = 20
    // Zero means the user's setting decides; a hot device lowers the pacing cap instead
    // of touching the negotiated encode parameters.
    private var thermalCap: UInt32 = 0
    var maxFPS: UInt32 { thermalCap > 0 ? min(outputFPS, thermalCap) : outputFPS }

    @objc(configureSSID:password:channel:)
    func configureSSID(_ ssid: String, password: String, channel: UInt32) -> Bool {
        guard !active else { return false }
        guard identity != nil else { return false }
        guard let address = Self.wifiAddress() ?? ReceiverConfiguration.personalHotspotAddress() else {
            status = "未发现可用 IPv4，请先连接 Wi-Fi 后重试"; return false
        }
        var value = ReceiverConfiguration(address: address, ssid: ssid, password: password,
                                         deviceID: ReceiverConfiguration.persistentDeviceID())
        value.name = "H6Link"
        value.port = 7000
        guard (1...196).contains(channel) else { status = "Wi-Fi 信道应在 1–196 范围内"; return false }
        value.wifiChannel = UInt8(channel)
        value.width = 1280; value.height = 720
        value.rightHandDrive = H6Settings.integer("H6RightHand") != 0
        value.audioEnabled = true
        do { try value.validate() }
        catch { status = error.localizedDescription; return false }
        outputFPS = UInt32(H6Settings.integer("H6FPS"))
        configuration = value
        status = "CarPlay 参数已就绪"
        return true
    }
    @objc func start() {
        // A VideoStart after a car-side pause resumes the session that is already paired.
        transcoder?.setMediaPaused(false)
        guard !active, configuration != nil, identity != nil else { return }
        active = true; began = ProcessInfo.processInfo.systemUptime
        receivedVideo = 0; convertedVideo = 0; receivedAudio = 0; dropped = 0; touches = 0; lines.removeAll()
        discardedInput = 0; skippedImages = 0; recoveryAttempts = 0
        resumeSessionNeeded = false; videoState = "等待视频"
        videoFormat = "等待视频格式"
        // Activate the audio session now, not on the first PCM buffer: a silent CarPlay
        // screen (no media playing) would otherwise leave iOS free to suspend the app.
        keepAlive.start { [weak self] message in self?.log(message) }
        beginSession()
    }
    private func beginSession() {
        guard active, let configuration, let identity else { return }
        generation = UUID()
        reset()
        let run = generation
        let inputBase = receivedVideo, discardedBase = discardedInput, skippedBase = skippedImages
        let converter = H6VideoTranscoder()
        transcoder = converter
        converter.setBackground(background)
        converter.setPreviewEnabled(previewEnabled)
        converter.setFrameCap(thermalCap > 0 ? Int(thermalCap) : 0)
        converter.onPreview = { [weak self] image in
            guard let self, self.active, self.generation == run, self.previewEnabled, !self.background else { return }
            self.previewHasFrame = true
            self.onPreview?(image)
        }
        converter.onState = { [weak self] message in
            guard let self, self.active, self.generation == run else { return }
            self.videoState = message; self.log(message)
        }
        converter.onFormat = { [weak self] format in
            guard let self, self.active, self.generation == run else { return }
            self.videoFormat = format
        }
        converter.onStatistics = { [weak self] received, discarded, skipped in
            guard let self, self.active, self.generation == run else { return }
            self.receivedVideo = inputBase + received
            self.discardedInput = discardedBase + discarded
            self.skippedImages = skippedBase + skipped
        }
        converter.onRecovery = { [weak self] in
            guard let self, self.active, self.generation == run else { return }
            self.recoverVideo()
        }
        converter.onLog = { [weak self] message in
            guard let self, self.active, self.generation == run else { return }
            self.log(message)
        }
        converter.onFailure = { [weak self] message in
            guard let self, self.active, self.generation == run else { return }
            self.status = message; self.log(message)
            self.videoState = message
            self.transcoder = nil
            // Keep confirmed USB sound and touch available when the codec fails.
        }
        converter.onVideo = { [weak self] data in
            guard let self, self.active, self.generation == run, self.transcoder != nil else { return }
            // Output pictures are independent IDRs, so discard the oldest on congestion.
            while !self.video.isEmpty && (self.video.count >= 3 || self.videoBytes + data.count > 6 * 1024 * 1024) {
                self.videoBytes -= self.video.removeFirst().count; self.dropped += 1
            }
            self.video.append(data); self.videoBytes += data.count; self.convertedVideo += 1
            self.videoState = "正在输出兼容视频"
            self.status = "CarPlay 视频已转码，等待车机显示确认"
        }
        receiver.onLog = { [weak self] message in
            guard let self, self.active, self.generation == run else { return }
            self.log(message)
        }
        receiver.onListening = { [weak self] port in
            guard let self, self.active, self.generation == run else { return }
            var actual = configuration; actual.port = port
            self.status = "正在请求本机 CarPlay，请接受系统提示"
            self.probe.start(configuration: actual, identity: identity)
        }
        receiver.onControlConnected = { [weak self] in
            guard let self, self.active, self.generation == run else { return }
            self.probe.didConnectControl()
        }
        receiver.onFailure = { [weak self] in
            guard let self, self.generation == run else { return }
            self.probe.stop(); self.active = false; self.reset(); self.keepAlive.stop()
            self.status = "CarPlay 接收失败，请停止后重试"
        }
        // The receiver queue only enqueues compressed data into the locked ingress.
        receiver.onVideo = nil
        receiver.onVideoInput = { [weak converter] data in converter?.append(data) }
        let audioSlots = self.audioSlots
        receiver.onPCM = { [weak self] buffer, stream in
            guard audioSlots.wait(timeout: .now()) == .success else { return }
            guard let packet = Self.pcmPacket(buffer, stream: stream) else { audioSlots.signal(); return }
            DispatchQueue.main.async { [weak self] in
                defer { audioSlots.signal() }
                guard let self, self.active, self.generation == run else { return }
                self.receivedAudio += 1
                guard self.audio.count < 32, self.audioBytes + packet.count <= 512 * 1024 else {
                    self.dropped += 1; return
                }
                self.audio.append(packet); self.audioBytes += packet.count
            }
        }
        probe.onLog = { [weak self] message in
            guard let self, self.active, self.generation == run else { return }; self.log(message)
        }
        probe.onStage = { [weak self] message in
            guard let self, self.active, self.generation == run else { return }; self.status = message
        }
        probe.onFinished = { [weak self] message in
            guard let self, self.generation == run else { return }
            self.status = message; self.active = false; self.receiver.stop(); self.reset()
            self.keepAlive.stop()
        }
        status = "启动独立 CarPlay 接收器"
        receiver.start(configuration: configuration, identity: identity, advertise: false)
    }
    private func recoverVideo() {
        guard !background else {
            resumeSessionNeeded = true
            videoState = "视频等待返回前台后重连"; log(videoState); return
        }
        guard recoveryAttempts < 2 else {
            status = "自动重连已达 2 次，请停止后重试"
            log(status); return
        }
        recoveryAttempts += 1
        // Invalidate old callbacks before shutting down their source session.
        generation = UUID(); let pending = generation
        releaseTouch()
        probe.stop(); receiver.stop(); reset()
        status = "正在恢复 CarPlay 视频会话"
        log("\(status)，第 \(recoveryAttempts)/2 次，USB 通道保留")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.active, self.generation == pending else { return }
            guard !self.background else { self.resumeSessionNeeded = true; return }
            self.beginSession()
        }
    }
    @objc func enterBackground() {
        cancelPreviewTouch()
        background = true
        guard active else { return }
        transcoder?.setBackground(true)
        log("应用进入后台，继续纯软件视频转换与 USB 音频转发")
        if receivedAudio == 0 { log("尚未收到 PCM，后台音频未启动，持续后台运行尚无保证") }
    }
    @objc func enterForeground() {
        let returning = background; background = false
        guard active, returning else { return }
        log("应用返回前台，检查视频恢复状态")
        recoveryAttempts = 0
        if resumeSessionNeeded || transcoder == nil {
            resumeSessionNeeded = false; recoverVideo()
        } else { transcoder?.setBackground(false) }
    }
    @objc func stop() {
        releaseTouch()
        active = false; generation = UUID()
        resumeSessionNeeded = false
        probe.stop(); receiver.stop(); reset(); status = "CarPlay 输入已停止"
        keepAlive.stop()
    }
    func reset() {
        releaseTouch(); previewHasFrame = false
        transcoder?.stop(); transcoder = nil
        video.removeAll(); audio.removeAll(); videoBytes = 0; audioBytes = 0
    }
    func nextVideo() -> Data? {
        guard !video.isEmpty else { return nil }
        let data = video.removeFirst(); videoBytes -= data.count; return data
    }
    func nextAudio() -> Data? {
        guard !audio.isEmpty else { return nil }
        let data = audio.removeFirst(); audioBytes -= data.count; return data
    }
    func hardKey(_ key: UInt32) -> Bool {
        guard active else { return false }
        let report = h6MediaKeyReport(key)
        guard report != 0 else { return false }
        receiver.mediaKey(report: report)
        return true
    }
    func touchKind(_ kind: UInt32, action: UInt32, x: UInt32, y: UInt32) {
        guard active else { return }
        // Vehicle input takes ownership. A local drag cannot resume until a new finger-down.
        cancelPreviewTouch()
        touchOwner = .car
        switch kind {
        case 0x68003:   // TouchUp without a press in this stream.
            sendTouch(x: x, y: y, down: false)
        case 0x68005, 0x68006:   // Click and double click both arrive as a single press.
            sendTouch(x: x, y: y, down: true)
            sendTouch(x: x, y: y, down: false)
        case 0x68007:   // Long press holds the finger until the car reports the release.
            sendTouch(x: x, y: y, down: true)
            holdTouch(releaseAfter: 1.2)
        case 0x68001:   // TouchAction carries press, release and cancel.
            sendTouch(x: x, y: y, down: action != 1 && action != 3)
        default:        // TouchDown, TouchBegin and TouchMove continue the drag.
            sendTouch(x: x, y: y, down: true)
        }
    }
    // A long press that never reports a release must not leave CarPlay holding a finger.
    private func holdTouch(releaseAfter delay: TimeInterval) {
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.touching, self.touchOwner == .car else { return }
            self.releaseTouch()
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    // The car paused or reset its video port: drop the queued media, keep the session.
    func discardMedia() {
        releaseTouch()
        video.removeAll(); audio.removeAll(); videoBytes = 0; audioBytes = 0
        // Decoding continues so the next VideoStart shows a picture immediately, but the
        // encoder idles while nothing is being displayed.
        transcoder?.setMediaPaused(true)
    }
    private func log(_ message: String) {
        H6Journal.append(String(format: "CarPlay +%.2fs  %@", ProcessInfo.processInfo.systemUptime - began, message))
        lines.append(String(format: "+%.2fs  %@", ProcessInfo.processInfo.systemUptime - began, message))
        if lines.count > 100 { lines.removeFirst(lines.count - 100) }
    }
    private static func wifiAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var entry = first
        while let current = entry {
            defer { entry = current.pointee.ifa_next }
            guard String(cString: current.pointee.ifa_name) == "en0",
                  current.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = current.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }
    // Native float planes -> shared C mixer's bounded, interleaved s16 PCM input.
    private static func pcmPacket(_ buffer: AVAudioPCMBuffer, stream: Int) -> Data? {
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        let rate = Int(buffer.format.sampleRate)
        guard frames > 0, (1...2).contains(channels), (8000...96000).contains(rate),
              frames <= rate / 5, let planes = buffer.floatChannelData else { return nil }
        var result = Data(count: 16 + frames * channels * 2)
        result.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            bytes[0] = 2; bytes[1] = UInt8(channels)
            for i in 0..<4 { bytes[4+i] = UInt8(truncatingIfNeeded: rate >> (24-8*i)) }
            for i in 0..<4 { bytes[12+i] = UInt8(truncatingIfNeeded: stream >> (24-8*i)) }
            for frame in 0..<frames { for channel in 0..<channels {
                let sample = planes[channel][frame]
                let finite = sample.isFinite ? max(-1, min(1, sample)) : 0
                let value = Int16(max(-32768, min(32767, Int(finite * 32768))))
                let at = 16 + 2 * (frame * channels + channel)
                bytes[at] = UInt8(truncatingIfNeeded: value)
                bytes[at+1] = UInt8(truncatingIfNeeded: UInt16(bitPattern: value) >> 8)
            } }
        }
        return result
    }
}
