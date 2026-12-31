// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import VideoToolbox
import CoreImage

private struct H6VideoCodecError: LocalizedError {
    let status: OSStatus
    let stage: String
    var errorDescription: String? { "视频\(stage)失败，系统错误 \(status)" }
}

/// Converts the phone's H.264 stream to the format used by the tested USB clips.
/// All codec state belongs to queue. Public callbacks are delivered on main.
final class H6VideoTranscoder {
    private let queue = DispatchQueue(label: "H6Link.video", qos: .userInitiated)
    private let inputLock = NSLock()
    private let outputSlots = DispatchSemaphore(value: 3)
    private var inputs = [Data]()
    private var inputBytes = 0
    private var pumping = false
    private var inputClosed = false
    private var inputGaps = 0
    private var inputCount = 0
    private var inputDropped = 0
    private var active = true
    private var sps: Data?
    private var pps: Data?
    private var format: CMVideoFormatDescription?
    private var decoder: VTDecompressionSession?
    private var encoder: VTCompressionSession?
    private var waitingForIDR = true
    private var frame: Int64 = 0
    private var decodedFrames: Int64 = 0
    private var observedGap = 0
    private var latestImage: CVPixelBuffer?
    private var encodingScheduled = false
    private var lastEncoded = 0.0
    private var coalesced = 0
    private var nextStatistics = 0.0
    private var recovery = H6VideoRecoveryPolicy()
    private var keyframeEpoch = 0
    private var recoveryRequested = false
    private var recovering = false
    private var pool: CVPixelBufferPool?
    private let images = CIContext(options: [.cacheIntermediates: false])
    private let colors = CGColorSpaceCreateDeviceRGB()
    var onVideo: ((Data) -> Void)?
    var onLog: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var onRecovery: (() -> Void)?
    var onStatistics: ((Int, Int, Int) -> Void)?
    var onState: ((String) -> Void)?
    deinit { closeCodecs() }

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
        closeInput()
        queue.async { self.active = false; self.closeCodecs() }
    }
    func setBackground(_ background: Bool) {
        queue.async {
            guard self.active else { return }
            self.recovery.background = background ? 1 : 0
            guard !background else { return }
            let needed = h6VideoRecoveryForeground(&self.recovery) != 0
            if needed || (self.waitingForIDR && self.frame > 0) {
                self.recoveryRequested = false; self.recovering = true
                self.closeCodecs(); self.waitingForIDR = true
                self.discardPending()
                self.log("已返回前台，重新创建视频编解码会话并等待关键帧")
                self.state("正在恢复视频，等待关键帧")
                self.waitForKeyframe()
            }
        }
    }
    private func discardPending() {
        inputLock.lock()
        inputDropped += inputs.count; inputs.removeAll(); inputBytes = 0
        inputLock.unlock()
    }
    private func state(_ message: String) {
        let callback = onState
        DispatchQueue.main.async { callback?(message) }
    }
    private func waitForKeyframe() {
        keyframeEpoch += 1; let epoch = keyframeEpoch
        queue.asyncAfter(deadline: .now() + 2) {
            guard self.active, self.keyframeEpoch == epoch, self.waitingForIDR else { return }
            guard self.recovery.background == 0 else {
                self.state("后台等待关键帧或系统视频资源，返回前台后恢复"); return
            }
            self.requestRecovery()
        }
    }
    private func requestRecovery() {
        guard !recoveryRequested else { return }; recoveryRequested = true
        let callback = onRecovery
        DispatchQueue.main.async { callback?() }
    }
    private func handle(_ error: Error) {
        guard let codec = error as? H6VideoCodecError else { fail(error.localizedDescription); return }
        let action = h6VideoRecoveryError(&recovery, codec.status, ProcessInfo.processInfo.systemUptime)
        guard action != H6VideoFatal else { fail(error.localizedDescription); return }
        closeCodecs(); waitingForIDR = true; recovering = true; discardPending()
        log("\(codec.localizedDescription)，释放旧会话，资源恢复尝试 \(recovery.attempts)/3")
        if action == H6VideoWaitForeground {
            state("后台视频资源暂不可用，返回前台后恢复")
        } else if action == H6VideoRestartSession {
            state("视频资源多次失效，正在请求重连"); requestRecovery()
        } else {
            state("视频会话已失效，正在等待资源与关键帧恢复"); waitForKeyframe()
        }
    }
    private func closeInput() {
        inputLock.lock(); inputClosed = true; inputs.removeAll(); inputBytes = 0; inputLock.unlock()
    }
    private func drainInput() {
        inputLock.lock()
        guard !inputClosed, !inputs.isEmpty else { pumping = false; inputLock.unlock(); return }
        let unit = inputs.removeFirst(), gap = inputGaps
        inputBytes -= unit.count
        inputLock.unlock()
        guard active else { return }
        if gap != observedGap {
            observedGap = gap; waitingForIDR = true; latestImage = nil
            log("视频输入突发，丢弃积压并等待新关键帧恢复")
            waitForKeyframe()
        }
        autoreleasepool {
            do { try convert(unit) }
            catch { handle(error) }
        }
        statistics()
        // Yield between input units so the latest decoded image can be encoded on time.
        if active { queue.async { self.drainInput() } }
    }
    private func statistics(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now >= nextStatistics else { return }
        nextStatistics = now + 1
        inputLock.lock(); let received = inputCount, dropped = inputDropped; inputLock.unlock()
        let callback = onStatistics, skipped = coalesced
        DispatchQueue.main.async { callback?(received, dropped, skipped) }
    }
    private func log(_ message: String) {
        let callback = onLog
        DispatchQueue.main.async { callback?(message) }
    }
    private func fail(_ message: String) {
        guard active else { return }
        active = false; closeInput(); closeCodecs(); statistics(force: true)
        let callback = onFailure
        DispatchQueue.main.async { callback?(message) }
    }
    private func check(_ status: OSStatus, _ stage: String) throws {
        guard status == noErr else { throw H6VideoCodecError(status: status, stage: stage) }
    }
    private func closeCodecs() {
        if let decoder { VTDecompressionSessionInvalidate(decoder) }
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        decoder = nil; encoder = nil; format = nil; pool = nil
        latestImage = nil
    }
    private func prepareDecoder() throws {
        guard let sps, let pps else { return }
        if let decoder { VTDecompressionSessionInvalidate(decoder) }; decoder = nil
        var description: CMVideoFormatDescription?
        let status = sps.withUnsafeBytes { s in pps.withUnsafeBytes { p in
            let pointers = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
            let sizes = [sps.count, pps.count]
            return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault,
                parameterSetCount: 2, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: 4, formatDescriptionOut: &description)
        } }
        try check(status, "参数解析")
        guard let description else { throw ConfigurationError("视频参数不可用") }
        let dimensions = CMVideoFormatDescriptionGetDimensions(description)
        guard dimensions.width > 0, dimensions.height > 0, dimensions.width <= 4096, dimensions.height <= 4096 else {
            throw ConfigurationError("视频尺寸超出处理范围")
        }
        let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:]]
        try check(VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: description,
            decoderSpecification: nil, imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil, decompressionSessionOut: &decoder), "解码器创建")
        format = description; waitingForIDR = true
        let bytes = [UInt8](sps)
        log("CarPlay 视频参数 \(dimensions.width)×\(dimensions.height)，profile \(bytes.count > 1 ? Int(bytes[1]) : 0)，level \(bytes.count > 3 ? Int(bytes[3]) : 0)")
    }
    private func prepareEncoder() throws {
        try check(VTCompressionSessionCreate(allocator: kCFAllocatorDefault, width: 1280, height: 720,
            codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &encoder), "编码器创建")
        guard let encoder else { throw ConfigurationError("视频编码器不可用") }
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_Baseline_3_1,
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_AllowTemporalCompression: false,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 1,
            kVTCompressionPropertyKey_ExpectedFrameRate: 20,
            kVTCompressionPropertyKey_AverageBitRate: 8_000_000]
        try check(VTSessionSetProperties(encoder, propertyDictionary: properties as CFDictionary), "编码参数设置")
        try check(VTCompressionSessionPrepareToEncodeFrames(encoder), "编码准备")
        let attributes: [CFString: Any] = [kCVPixelBufferWidthKey: 1280, kCVPixelBufferHeightKey: 720,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:]]
        try check(CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool), "缩放缓冲创建")
        log("CarLife 视频转码已就绪，1280×720 Baseline 3.1，全关键帧，最高 20 fps")
    }
    private func convert(_ unit: Data) throws {
        guard !unit.isEmpty, unit.count <= 2 * 1024 * 1024 else { throw ConfigurationError("视频输入长度无效") }
        guard h6VideoRecoveryReady(&recovery, ProcessInfo.processInfo.systemUptime) != 0 else {
            inputLock.lock(); inputDropped += 1; inputLock.unlock(); return
        }
        let units = try AnnexB.units(in: unit)
        var picture = [Data](), changed = false, keyframe = false
        for nal in units {
            guard !nal.isEmpty, nal.first! & 128 == 0 else { throw ConfigurationError("视频 NAL 无效") }
            if nal.first! & 31 == 7 || nal.first! & 31 == 8 {
                guard nal.count >= 2, nal.count <= 4096 else { throw ConfigurationError("视频参数长度无效") }
            }
            switch nal.first! & 31 {
            case 7: if sps != nal { sps = nal; changed = true }
            case 8: if pps != nal { pps = nal; changed = true }
            case 1, 5: picture.append(nal); keyframe = keyframe || nal.first! & 31 == 5
            default: break
            }
        }
        if changed || decoder == nil { try prepareDecoder() }
        guard !picture.isEmpty else { return }
        guard let decoder, let format else { return }
        if waitingForIDR && !keyframe {
            inputLock.lock(); inputDropped += 1; inputLock.unlock(); return
        }
        let bytes = try AnnexB.lengthPrefixed(picture)
        var block: CMBlockBuffer?
        try check(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: bytes.count, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: bytes.count, flags: 0, blockBufferOut: &block), "帧缓冲创建")
        guard let block else { throw ConfigurationError("视频帧缓冲不可用") }
        try check(bytes.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block,
            offsetIntoDestination: 0, dataLength: bytes.count) }, "帧复制")
        var sample: CMSampleBuffer?, size = bytes.count
        let pts = CMTime(value: decodedFrames, timescale: 30)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        try check(CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample), "解码帧构造")
        guard let sample else { throw ConfigurationError("视频解码帧不可用") }
        var image: CVPixelBuffer?, decodeStatus: OSStatus = noErr
        // With both flags clear, the output handler completes before this returns.
        try check(VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, buffer, _, _ in
            decodeStatus = status; image = buffer
        }, "解码提交")
        try check(decodeStatus, "解码")
        guard let image else { throw ConfigurationError("视频解码未产生图像") }
        if waitingForIDR, observedGap > 0 || recovering { log("已收到关键帧，视频解码恢复") }
        waitingForIDR = false; decodedFrames += 1
        if latestImage != nil { coalesced += 1 }
        latestImage = image
        guard !encodingScheduled else { return }
        encodingScheduled = true
        let delay = max(0, lastEncoded + 1.0 / 20 - ProcessInfo.processInfo.systemUptime)
        queue.asyncAfter(deadline: .now() + delay) {
            self.encodingScheduled = false
            guard self.active, let image = self.latestImage else { return }
            self.latestImage = nil
            autoreleasepool {
                do { try self.encode(image) }
                catch { self.handle(error) }
            }
        }
    }
    private func encode(_ image: CVPixelBuffer) throws {
        if encoder == nil { try prepareEncoder() }
        guard let encoder else { return }
        let pts = CMTime(value: frame, timescale: 20)
        let outputImage = try scaled(image)
        let callback = onVideo, logCallback = onLog
        let first = frame == 0
        var encoded: Data?, encodeStatus: OSStatus = noErr, encodeError: Error?
        try check(VTCompressionSessionEncodeFrame(encoder, imageBuffer: outputImage, presentationTimeStamp: pts,
            duration: .invalid, frameProperties: [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary,
            infoFlagsOut: nil) { status, _, buffer in
                encodeStatus = status
                guard status == noErr, let buffer else { return }
                do { encoded = try Self.annexB(buffer) }
                catch { encodeError = error }
        }, "编码提交")
        // Bound retained pixel buffers and complete callbacks before the next input.
        try check(VTCompressionSessionCompleteFrames(encoder, untilPresentationTimeStamp: pts), "编码完成")
        try check(encodeStatus, "编码输出")
        if let encodeError { throw encodeError }
        guard let encoded else { throw ConfigurationError("视频编码未产生码流") }
        if recovering {
            recovering = false; recoveryRequested = false
            state("视频编解码已恢复"); log("视频编解码恢复成功")
        }
        frame += 1; lastEncoded = ProcessInfo.processInfo.systemUptime
        // Bound pictures retained by pending main-thread callbacks as well as the USB queue.
        guard outputSlots.wait(timeout: .now()) == .success else { coalesced += 1; return }
        let slots = outputSlots
        DispatchQueue.main.async {
            defer { slots.signal() }
            if first { logCallback?("首张视频已解码并重新编码，\(encoded.count) 字节") }
            callback?(encoded)
        }
    }
    private func scaled(_ image: CVPixelBuffer) throws -> CVPixelBuffer {
        if CVPixelBufferGetWidth(image) == 1280 && CVPixelBufferGetHeight(image) == 720 { return image }
        guard let pool else { throw ConfigurationError("视频缩放缓冲不可用") }
        var target: CVPixelBuffer?
        try check(CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &target), "缩放缓冲分配")
        guard let target else { throw ConfigurationError("视频缩放缓冲分配失败") }
        let source = CIImage(cvPixelBuffer: image), bounds = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let scale = min(1280 / source.extent.width, 720 / source.extent.height)
        let transformed = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (1280 - source.extent.width * scale) / 2,
                                             y: (720 - source.extent.height * scale) / 2))
        let background = CIImage(color: .black).cropped(to: bounds)
        images.render(transformed.composited(over: background), to: target, bounds: bounds, colorSpace: colors)
        return target
    }
    private static func annexB(_ sample: CMSampleBuffer) throws -> Data {
        guard CMSampleBufferDataIsReady(sample), let format = CMSampleBufferGetFormatDescription(sample),
              let block = CMSampleBufferGetDataBuffer(sample) else { throw ConfigurationError("视频编码输出无效") }
        var result = Data(), headerSize: Int32 = 0
        for index in 0..<2 {
            var pointer: UnsafePointer<UInt8>?, size = 0, count = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index,
                parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: &count, nalUnitHeaderLengthOut: &headerSize)
            guard status == noErr, let pointer, size > 0, size <= 4096 else { throw ConfigurationError("视频输出参数无效") }
            // Validate the encoder really produced the requested compatibility profile.
            if index == 0 {
                guard size >= 4, pointer[1] == 66, pointer[3] <= 31 else { throw ConfigurationError("编码器未输出 Baseline 3.1 视频") }
            }
            result.append(contentsOf: [0, 0, 0, 1]); result.append(pointer, count: size)
        }
        guard headerSize == 4 else { throw ConfigurationError("视频输出 NAL 长度格式无效") }
        let length = CMBlockBufferGetDataLength(block)
        guard length > 0, length <= 2 * 1024 * 1024 else { throw ConfigurationError("视频输出长度无效") }
        var bytes = Data(count: length)
        let status = bytes.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
        guard status == noErr else { throw ConfigurationError("视频输出复制失败") }
        var offset = 0, idr = false
        while offset < bytes.count {
            guard bytes.count - offset >= 4 else { throw ConfigurationError("视频输出 NAL 头不完整") }
            let n = Int(bytes.be32(offset)); offset += 4
            guard n > 0, n <= bytes.count - offset else { throw ConfigurationError("视频输出 NAL 长度不符") }
            idr = idr || bytes.byte(offset) & 31 == 5
            result.append(contentsOf: [0, 0, 0, 1]); result.append(bytes.subdata(in: offset..<offset+n)); offset += n
        }
        guard idr, result.count <= 2 * 1024 * 1024 else { throw ConfigurationError("视频输出缺少关键帧或超过上限") }
        return result
    }
}
