// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import AVFoundation

/// One connection-level owner for wired background rendering. Received streams
/// never activate, reconfigure or deactivate this session. Background execution
/// and recovery still depend on iOS policy and the output route.
final class H6SilentKeepAlive {
    private let queue = h6AudioSessionQueue()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var silence: AVAudioPCMBuffer?
    private var running = false
    private var activated = false
    private var interrupted = false
    private var recoveries = 0
    private var generation = UUID()
    private var observers: [NSObjectProtocol] = []
    private var watchdog: DispatchSourceTimer?
    private var onLog: ((String) -> Void)?

    func start(log: @escaping (String) -> Void) {
        queue.async {
            guard !self.running else { return }
            self.running = true; self.interrupted = false; self.recoveries = 0
            self.generation = UUID(); self.onLog = log
            do {
                try self.startGraph()
                self.observeSession()
                log("后台音频由有线连接统一管理，单条音频流结束不关闭会话")
            } catch {
                self.finish()
                log("后台音频会话提前激活失败: \(error.localizedDescription)")
            }
        }
    }

    private func startGraph() throws {
        let session = AVAudioSession.sharedInstance()
        if !activated {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            activated = true
        }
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
        let candidate = AVAudioEngine(), node = AVAudioPlayerNode()
        engine = candidate; player = node; silence = buffer
        candidate.attach(node)
        candidate.connect(node, to: candidate.mainMixerNode, format: format)
        node.volume = 0
        try candidate.start()
        node.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        node.play()
        let routes = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        onLog?(String(format: "后台音频会话已激活 · 路由 %@ · 音量 %.2f · 混音 %d", routes, session.outputVolume,
                      session.categoryOptions.contains(.mixWithOthers) ? 1 : 0))
    }

    private func clearGraph() {
        player?.stop(); engine?.stop()
        player = nil; engine = nil; silence = nil
    }

    private func observeSession() {
        let run = generation
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                self?.queue.async { [weak self] in
                    guard let self, self.running, self.generation == run else { return }
                    self.notification(note)
                }
            })
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self, self.running, self.generation == run, !self.interrupted,
                  self.engine?.isRunning != true else { return }
            self.recoverGraph()
        }
        watchdog = timer; timer.resume()
    }

    private func notification(_ note: Notification) {
        if note.name == AVAudioSession.interruptionNotification {
            guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
                  let type = AVAudioSession.InterruptionType(rawValue: value.uintValue) else { return }
            if type == .began {
                interrupted = true; activated = false; clearGraph()
                onLog?("后台音频收到系统中断，等待恢复许可")
                return
            }
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            interrupted = !AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            onLog?("后台音频系统中断结束 · 允许恢复 \(!interrupted)")
        } else {
            activated = false; clearGraph()
            onLog?("后台音频服务已重置")
        }
        // The watchdog applies a two-second retry interval and a connection-wide cap.
    }

    private func recoverGraph() {
        guard recoveries < 3 else { return }
        recoveries += 1; clearGraph()
        do {
            try startGraph()
            onLog?("后台音频引擎已恢复 \(recoveries)/3")
        } catch {
            clearGraph()
            onLog?("后台音频引擎恢复失败 \(recoveries)/3: \(error.localizedDescription)")
        }
    }

    // All work, including failed starts and teardown, stays on the shared queue.
    private func finish() {
        running = false; generation = UUID()
        watchdog?.cancel(); watchdog = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll(); clearGraph()
        if activated { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        activated = false; onLog = nil
    }

    func stop() { queue.async { self.finish() } }
}
