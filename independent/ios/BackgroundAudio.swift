// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import AVFoundation

/// Optional rendering of received PCM. Engine setup never runs on RTSP or decode queues.
final class H6BackgroundAudio {
    private static let queue = DispatchQueue(label: "H6Link.backgroundAudio", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 12)
    private let state = State()
    private let lock = NSLock()
    private var stopped = false
    var onLog: ((String) -> Void)?

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        guard !stopped, slots.wait(timeout: .now()) == .success else { lock.unlock(); return }
        let state = self.state, slots = self.slots, callback = onLog
        Self.queue.async {
            defer { slots.signal() }
            autoreleasepool { state.append(buffer, log: callback) }
        }
        lock.unlock()
    }
    func stop() {
        lock.lock()
        guard !stopped else { lock.unlock(); return }
        stopped = true
        let state = self.state
        Self.queue.async { state.stop() }
        lock.unlock()
    }
    deinit { stop() }

    // Confined to the shared rendering queue. Constructors allocate no audio graph.
    private final class State {
        private static var streams = 0
        private var engine: AVAudioEngine?
        private var player: AVAudioPlayerNode?
        private var failed = false
        private var queued = 0
        private var playing = false
        private var active = true
        private var format: AVAudioFormat?
        private var activated = false

        func append(_ buffer: AVAudioPCMBuffer, log: ((String) -> Void)?) {
            guard active, !failed else { return }
            do {
                if engine == nil {
                    let began = ProcessInfo.processInfo.systemUptime
                    log?("Preparing optional background audio on its own queue")
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                    try session.setActive(true)
                    activated = true
                    let candidate = AVAudioEngine(), node = AVAudioPlayerNode()
                    // Activate the session before creating and connecting the output graph.
                    guard candidate.outputNode.outputFormat(forBus: 0).sampleRate > 0 else {
                        throw ConfigurationError("Background audio output route unavailable")
                    }
                    candidate.attach(node)
                    candidate.connect(node, to: candidate.mainMixerNode, format: buffer.format)
                    node.volume = 0
                    try candidate.start()
                    engine = candidate; player = node; format = buffer.format; Self.streams += 1
                    log?(String(format: "Background audio rendering active; local output muted, PCM forwarded to USB (%.3fs)", ProcessInfo.processInfo.systemUptime - began))
                }
                guard let player, let format else { return }
                let frames = Int(buffer.frameLength), rate = Int(format.sampleRate)
                // This optional queue cannot block or discard the separately forwarded USB PCM.
                guard buffer.format == format, queued + frames <= rate / 2 else { return }
                queued += frames
                player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    H6BackgroundAudio.queue.async { [weak self] in
                        guard let self, self.active else { return }
                        self.queued = max(0, self.queued - frames)
                    }
                }
                if !playing, queued >= rate / 25 { player.play(); playing = true }
            } catch {
                failed = true
                log?("Background audio unavailable; USB forwarding continues: \(error.localizedDescription)")
                if activated, Self.streams == 0 { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
                activated = false
            }
        }
        func stop() {
            guard active else { return }; active = false
            player?.stop(); engine?.stop()
            if engine != nil { Self.streams -= 1 }
            player = nil; engine = nil; queued = 0
            if activated, Self.streams == 0 { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            activated = false
        }
    }
}

/// Holds the audio session open from connect time. The graph renders one second of
/// silence, looped at volume zero, so iOS keeps granting background time while the car
/// shows a silent CarPlay screen and no PCM has arrived yet.
final class H6SilentKeepAlive {
    private let queue = DispatchQueue(label: "H6Link.keepAlive", qos: .utility)
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var silence: AVAudioPCMBuffer?
    private var running = false

    func start(log: @escaping (String) -> Void) {
        queue.async {
            guard !self.running else { return }
            self.running = true
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
                guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2),
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000) else {
                    throw ConfigurationError("静音保活缓冲不可用")
                }
                buffer.frameLength = 48000
                if let planes = buffer.floatChannelData {
                    for channel in 0..<Int(format.channelCount) {
                        memset(planes[channel], 0, 48000 * MemoryLayout<Float>.size)
                    }
                }
                let engine = AVAudioEngine(), node = AVAudioPlayerNode()
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: format)
                node.volume = 0
                try engine.start()
                node.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
                node.play()
                self.engine = engine; self.player = node; self.silence = buffer
                log("已提前激活后台音频会话，静音保活")
            } catch {
                self.running = false
                log("后台音频会话提前激活失败: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        queue.async {
            guard self.running else { return }
            self.running = false
            self.player?.stop(); self.engine?.stop()
            self.player = nil; self.engine = nil; self.silence = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
