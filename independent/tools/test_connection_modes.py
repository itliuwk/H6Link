"""Execute shared mode policy, decode-only canvas and bounded local PCM scheduling.
UIKit, AVAudioEngine routes and iPhone sessions still require device validation.
"""
# SPDX-License-Identifier: GPL-3.0-or-later
import hashlib
import importlib.util
import json
import os
import subprocess
import tempfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('h6build',ROOT/'build.py')
base=importlib.util.module_from_spec(spec); spec.loader.exec_module(base)

def test():
    env=dict(os.environ); env['PATH']=str(base.DEFAULT_LLVM)+os.pathsep+env.get('PATH','')
    libraries=Path(os.environ['TEMP'])/'H6Link-software-video/host/install'
    with tempfile.TemporaryDirectory(prefix='h6-modes-') as temporary:
        for name in ('connection_mode','local_audio','local_display'):
            exe=Path(temporary)/(name+'.exe')
            command=[str(base.DEFAULT_LLVM/'x86_64-w64-mingw32-clang.exe'),'-O2','-Wall','-Werror',
                     '-Wno-unused-function','-I',str(ROOT.parent),'-I',str(libraries/'include'),
                     str(ROOT/'tools'/f'{name}_test.c'),'-o',str(exe)]
            if name=='local_display':
                command += ['-L',str(libraries/'lib'),'-lavcodec','-lavutil','-lx264','-lwinpthread','-lbcrypt','-lole32','-luuid']
            subprocess.run(command,check=True)
            subprocess.run([str(exe)],env=env,check=True)
    paths=['ios/ConnectionMode.h','ios/LocalAudioClock.h','ios/LocalAudioRoute.h','ios/Main.m','ios/CarPlaySource.h','ios/CarPlaySource.swift',
           'ios/AudioOutput.h','ios/AudioOutput.m','ios/BackgroundAudio.swift','ios/Settings.m','ios/SoftwareVideo.swift',
           'ios/SoftwareVideo.c','ios/CarLifeSink.m','vendor/tds-car-kit/App/NativeReceiver.swift',
           'vendor/tds-car-kit/App/ReceiverConfiguration.swift','vendor/tds-car-kit/App/CarPlayMediaSession.swift',
           'tools/local_audio_test.c','tools/connection_mode_test.c','tools/local_display_test.c']
    main=(ROOT/'ios/Main.m').read_text(encoding='utf-8')
    def method(signature): return main.split('- ('+signature+' {',1)[1].split('\n- (',1)[0]
    select=method('void)changeDisplayMode')
    assert select.index('h6SelectConnectionMode(')<select.index('setInteger:connectionMode.mode')
    start=method('void)startConnectionAutomatically:(BOOL)automatic')
    assert start.index('configureSSID:')<start.index('h6BeginConnection(')<start.index('[controller->carplay start]')
    assert '[localAudio startLocalWithPrebufferFrames:' in start
    assert start.index('completion:^{')<start.index('[controller->carplay start]')
    assert 'controller->localAudio==audio && !controller->stoppingConnection && [controller isRunning]' in start
    assert '[carplay setAudioConsumer:' in start
    assert '} else { [sink start]; }' in start
    stop=method('void)stop')
    assert stop.index('stoppingConnection=YES')<stop.index('[localAudio stop]')<stop.index('[carplay stopWithCompletion:')<stop.index('h6EndConnection(')
    assert 'h6EndConnection' not in method('void)update:(NSTimer *)timer')
    assert 'control.enabled=![self isRunning]' in main
    assert 'mode.enabled=![self isRunning] && connectionMode.mode==H6WiredMode' in main
    assert '@"H6DisplayMode":@0' in (ROOT/'ios/Settings.m').read_text(encoding='utf-8')
    source=(ROOT/'ios/CarPlaySource.swift').read_text(encoding='utf-8')
    assert 'if !localDisplay { keepAlive.start' in source
    assert 'backgroundAudioRendering' not in source
    assert 'H6VideoTranscoder(localDisplay: localDisplay)' in source
    assert 'receiver.stop {\n            h6AudioSessionQueue().async { DispatchQueue.main.async(execute: completion) }' in source
    sink=(ROOT/'ios/CarLifeSink.m').read_text(encoding='utf-8').split('- (void)start {',1)[1]
    assert sink.index('[source setAudioConsumer:')<sink.index('enabled = 1;')
    video=(ROOT/'ios/SoftwareVideo.swift').read_text(encoding='utf-8')
    display=video.split('                if self.localDisplay {',1)[1].split('                var pointer:',1)[0]
    assert 'h6SoftVideoPrepareDisplay' in display and 'h6SoftVideoEncode' not in display
    assert 'localDisplay && (!previewEnabled || background)' in video
    audio=(ROOT/'ios/AudioOutput.m').read_text(encoding='utf-8')
    assert 'h6TakeLocalPCM(&mixer' in audio and 'AVAudioPlayerNodeCompletionDataRendered' in audio
    assert 'now-localProgress>.75' in audio and 'stats.graphRecoveries++' in audio
    assert '本机音频路由' in audio and 'AVAudioSessionPortOverrideSpeaker' in audio
    assert 'AVAudioSessionCategoryPlayAndRecord' in audio
    assert 'h6LocalRouteStep(&routeRecovery,[self hasRemoteLocalRoute],now)' in audio
    assert 'if (engine && ![self ensureLocalRoute:now]) return;' in audio
    assert 'dispatch_async(dispatch_get_main_queue(),completion)' in audio
    assert 'requestRecordPermission' not in audio and 'inputNode' not in audio
    assert 'controller->localAudioLog.count>32' in main and 'audio.renderedBytes,audio.graphRecoveries' in main
    assert 'localAudioRoute ?: @"本机音频输出尚未启动"' in main
    assert 'if (!sessionActivated && (' in audio and 'AVAudioSessionCategoryOptionMixWithOthers' in audio
    assert 'if (engine.running) return;' in audio
    assert 'epoch == output->renderGeneration' in audio
    assert 'cancelled = YES' in audio and 'if (stopped) return' in audio
    assert 'AVAudioSessionInterruptionNotification' in audio and 'AVAudioSessionRouteChangeNotification' in audio
    result={'version':base.VERSION,'mode_policy_20000_cycles':'passed',
            'local_playback_latency_control_has_gaps_render_completion_has_none':'passed',
            'local_audio_simulated_seconds_per_prebuffer':600,'local_audio_prebuffers_ms':[60,80,120,160],
            'bounded_hardware_queue_sample_order_and_reset':'passed','decode_only_canvas_range_aspect_reset':'passed',
            'remote_route_feedback_block_30000_events_and_three_attempt_limit':'passed',
            'external_route_preservation_and_preconnection_audio_setup_source_checks':'passed',
            'local_output_route_and_render_counters_in_copied_summary_source_checks':'passed',
            'mode_routing_and_teardown_source_checks':'passed','ui_device_tested':False,'audio_device_tested':False,
            'source_sha256':{path:hashlib.sha256((ROOT/path).read_bytes()).hexdigest() for path in paths}}
    result['source_sha256']['../CarLifeOutput/Media.h']=hashlib.sha256((ROOT.parent/'CarLifeOutput/Media.h').read_bytes()).hexdigest()
    (ROOT/'dist').mkdir(exist_ok=True)
    (ROOT/f'dist/connection-modes-validation-{base.VERSION}.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    print(json.dumps(result,ensure_ascii=False))

if __name__=='__main__':test()
