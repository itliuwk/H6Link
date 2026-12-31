"""Source-level regressions for the iAP2 receiver integration.

These checks cover startup wiring and error propagation. They do not execute
Apple frameworks or prove that pairing, media negotiation or playback succeeds.
"""
# SPDX-License-Identifier: GPL-3.0-or-later
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
RECEIVER = (ROOT / 'vendor/tds-car-kit/App/NativeReceiver.swift').read_text(encoding='utf-8')
ADAPTER = (ROOT / 'ios/CarPlaySource.swift').read_text(encoding='utf-8')
AUDIO = (ROOT / 'vendor/tds-car-kit/App/CarPlayAudio.swift').read_text(encoding='utf-8')
BACKGROUND = (ROOT / 'ios/BackgroundAudio.swift').read_text(encoding='utf-8')
VIDEO = (ROOT / 'ios/SoftwareVideo.swift').read_text(encoding='utf-8')
CODEC = (ROOT / 'ios/SoftwareVideo.c').read_text(encoding='utf-8')
BUILD = (ROOT / 'build_carplay.py').read_text(encoding='utf-8')
MAIN = (ROOT / 'ios/Main.m').read_text(encoding='utf-8')


class ReceiverWiringTests(unittest.TestCase):
    def test_vehicle_media_keys_reach_separate_hid_with_press_and_release(self):
        sink = (ROOT / 'ios/CarLifeSink.m').read_text(encoding='utf-8')
        info = (ROOT / 'vendor/tds-car-kit/App/CarPlayInfo.swift').read_text(encoding='utf-8')
        session = (ROOT / 'vendor/tds-car-kit/App/CarPlayMediaSession.swift').read_text(encoding='utf-8')
        self.assertIn('[source hardKey:event.action]', sink)
        self.assertIn('func hardKey(_ key: UInt32) -> Bool', ADAPTER)
        self.assertIn('let report = h6MediaKeyReport(key)', ADAPTER)
        self.assertIn('receiver.mediaKey(report: report)', ADAPTER)
        self.assertIn('first(where: { $0.acceptsMediaKeys })', RECEIVER)
        self.assertIn('media.mediaKey(report: report)', RECEIVER)
        self.assertIn('hidDevices": [hid, mediaKeys]', info)
        self.assertIn('h6MediaKeyDescriptor()', info)
        method = session.split('    func mediaKey(report: UInt8)')[1].split('    private func sendHID')[0]
        self.assertIn('guard acceptsMediaKeys', method)
        self.assertLess(method.index('report: Data([report])'), method.index('report: Data([0])'))
        self.assertEqual(method.count('try sendHID(uuid: CarPlayInfo.mediaKeysID'), 2)
        self.assertIn('Media key write failed:', method)

    def test_runtime_video_uses_cpu_codec_and_preserves_codec_in_background(self):
        self.assertIn("ROOT / 'ios/SoftwareVideo.swift'", BUILD)
        self.assertNotIn("ROOT / 'ios/CarPlayVideo.swift'", BUILD)
        self.assertIn('h6SoftVideoDecode(codec', VIDEO)
        self.assertIn('h6SoftVideoEncode(codec', VIDEO)
        self.assertIn('avcodec_send_packet', CODEC)
        self.assertIn('x264_encoder_encode', CODEC)
        self.assertNotIn('VTDecompressionSession', VIDEO + CODEC)
        self.assertNotIn('import CoreImage', VIDEO)
        lifecycle = VIDEO.split('    func setBackground(')[1].split('    private func waitForKeyframe()')[0]
        self.assertNotIn('h6SoftVideoDestroy', lifecycle)
        self.assertNotIn('h6SoftVideoReset', lifecycle)

    def test_foreground_resumes_video_and_background_does_not_restart_sessions(self):
        self.assertIn('[carplay enterBackground]', MAIN)
        self.assertIn('[carplay enterForeground]', MAIN)
        self.assertIn('transcoder?.setBackground(false)', ADAPTER)
        self.assertIn('self.waitForKeyframe()', VIDEO)
        recovery = ADAPTER.split('    private func recoverVideo()')[1].split('    @objc func enterBackground()')[0]
        self.assertIn('guard !background else', recovery)
        self.assertIn('guard !self.background else', recovery)
        self.assertIn('resumeSessionNeeded = true', recovery)

    def test_external_audio_setup_defers_background_graph(self):
        initializer = AUDIO.split('    init(queue: DispatchQueue, secret:')[1].split('    private func receive(')[0]
        self.assertIn('private lazy var engine = AVAudioEngine()', AUDIO)
        self.assertIn('if localPlayback {\n            engine.attach(player)', initializer)
        self.assertNotIn('setActive(', initializer)
        self.assertNotIn('backgroundAudio?.append', initializer)
        self.assertIn('Self.queue.async {', BACKGROUND)
        self.assertLess(BACKGROUND.index('try session.setActive(true)'), BACKGROUND.index('let candidate = AVAudioEngine()'))
        receive = AUDIO.split('    private func receive(')[1].split('    func feedback(')[0]
        self.assertLess(receive.index('onPCM?(buffer)'), receive.index('backgroundAudio?.append(buffer)'))

    def test_external_feedback_does_not_wait_for_audio_queue(self):
        feedback = AUDIO.split('    func feedback(')[1].split('    func stop()')[0]
        self.assertLess(feedback.index('guard localPlayback else'), feedback.index('return queue.sync'))
        self.assertIn('if localPlayback, playing, let firstTimestamp', feedback)

    def test_compressed_video_bypasses_main_thread_delivery(self):
        self.assertIn('receiver.onVideoInput = { [weak converter] data in converter?.append(data) }', ADAPTER)
        self.assertLess(RECEIVER.index('if let inputCallback { inputCallback(data); return }'),
                        RECEIVER.index('guard self.videoSlots.wait'))

    def test_video_backlog_waits_for_keyframe_and_requests_recovery(self):
        self.assertNotIn('视频转码输入积压，请重新连接', VIDEO)
        self.assertIn('inputs.count >= 64 || inputBytes + unit.count > 8 * 1024 * 1024', VIDEO)
        self.assertIn('observedGap = gap; waitingForIDR = true; imagePending = false', VIDEO)
        self.assertIn('DispatchQueue.main.async { callback?() }', VIDEO)
        self.assertIn('converter.onRecovery =', ADAPTER)
        recovery = ADAPTER.split('    private func recoverVideo()')[1].split('    @objc func stop()')[0]
        self.assertIn('guard recoveryAttempts < 2', recovery)
        self.assertIn('self.active, self.generation == pending', recovery)
        self.assertIn('self.beginSession()', recovery)
        self.assertNotIn('self.start()', recovery)

    def test_video_pacing_preserves_predictive_decode_and_bounds_delivery(self):
        self.assertIn('params.i_fps_num = video->fps', CODEC)
        self.assertIn('params.i_keyint_max = 1', CODEC)
        self.assertIn('var maxFPS: UInt32 { thermalCap > 0 ? min(outputFPS, thermalCap) : outputFPS }', ADAPTER)
        self.assertIn('private let outputSlots = DispatchSemaphore(value: 3)', VIDEO)
        self.assertIn('imagePending = true', VIDEO)
        self.assertLess(VIDEO.index('h6SoftVideoDecode('), VIDEO.index('guard !encodingScheduled'))
        self.assertIn('lastEncoded + 1.0 / Double(encodeRate)', VIDEO)
        self.assertIn('defer { slots.signal() }', VIDEO)

    def test_video_quality_and_persistent_format_diagnostics(self):
        self.assertIn('params.rc.f_rf_constant = video->crf', CODEC)
        self.assertIn('params.rc.i_vbv_max_bitrate = video->mbps * 1000', CODEC)
        self.assertIn('x264_param_default_preset(&params, "superfast", "zerolatency")', CODEC)
        self.assertIn('params.vui.i_colmatrix = video->colorMatrix', CODEC)
        self.assertIn('scaleCoordinate(', CODEC)
        self.assertIn('converter.onFormat =', ADAPTER)
        self.assertIn('if format != self.reportedFormat', VIDEO)
        self.assertIn('h6SoftVideoOutputInfo(codec)', VIDEO)

    def test_direct_iap2_mode_keeps_discovery_disabled(self):
        self.assertIn('receiver.start(configuration: configuration, identity: identity, advertise: false)', ADAPTER)

    def test_pairing_identity_is_initialized_without_discovery_condition(self):
        self.assertIn('do { self.airPlayIdentity = try AirPlayCredentials() }', RECEIVER)
        self.assertNotRegex(RECEIVER, r'advertise\s*\?\s*try AirPlayCredentials')
        self.assertIn('SessionState(credentials: self.airPlayIdentity)', RECEIVER)

    def test_airplay_bonjour_is_explicitly_gated(self):
        self.assertIn('if advertise, let airPlayIdentity {', RECEIVER)
        self.assertIn('let advertiseDiscovery = advertise', RECEIVER)
        self.assertIn('if advertiseDiscovery {', RECEIVER)

    def test_all_listener_calls_preserve_discovery_choice(self):
        calls = re.findall(r'(?<!func )listen\(([^\n]+)\)', RECEIVER)
        self.assertEqual(len(calls), 3)
        for call in calls:
            self.assertIn('advertise: advertise', call)

    def test_rejection_propagates_to_adapter(self):
        self.assertIn(r'self.fail("Control connection rejected: \(error)")', RECEIVER)
        self.assertIn('self?.onFailure?()', RECEIVER)
        self.assertIn('CarPlay 接收失败，请停止后重试', ADAPTER)

    def test_existing_authentication_guards_remain_enabled(self):
        self.assertIn('guard state.cipher != nil, state.authenticated, let secret = state.verify?.mediaSecret', RECEIVER)
        self.assertIn('guard state.cipher == nil, let setup = state.setup', RECEIVER)
        self.assertIn('guard state.cipher == nil, let verify = state.verify', RECEIVER)
        self.assertIn('try setup.handle(request.body)', RECEIVER)
        self.assertIn('try verify.handle(request.body)', RECEIVER)
        self.assertIn('try MFiSAP.respond(to: request.body, identity: identity)', RECEIVER)


    def test_pause_stops_encoding_without_disturbing_decode(self):
        self.assertIn('private var mediaPaused = false', VIDEO)
        self.assertIn('guard !mediaPaused else { return }\n        scheduleEncode()', VIDEO)
        self.assertLess(VIDEO.index('h6SoftVideoDecode('), VIDEO.index('guard !mediaPaused'))
        self.assertIn('if imagePending { coalesced += 1 }; imagePending = true', VIDEO)
        self.assertIn('guard !value, self.imagePending else { return }', VIDEO)
        self.assertIn('transcoder?.setMediaPaused(true)', ADAPTER)
        self.assertIn('transcoder?.setMediaPaused(false)', ADAPTER)

    def test_thermal_cap_limits_pacing_without_renegotiating(self):
        self.assertIn('ProcessInfo.thermalStateDidChangeNotification', ADAPTER)
        self.assertIn('case .serious: cap = 15', ADAPTER)
        self.assertIn('case .critical: cap = 10', ADAPTER)
        self.assertIn('transcoder?.setFrameCap(cap > 0 ? Int(cap) : 0)', ADAPTER)
        self.assertIn('converter.setFrameCap(thermalCap > 0 ? Int(thermalCap) : 0)', ADAPTER)
        self.assertIn('self.frameCap = value', VIDEO)
        # Encoding pacing follows the cap; x264 parameters are never rewritten.
        self.assertNotIn('h6SoftVideoConfigure(', VIDEO.split('func setFrameCap(')[1].split('func setMediaPaused(')[0])


if __name__ == '__main__':
    unittest.main(verbosity=2)
