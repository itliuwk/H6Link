"""Validate settings, UI/export wiring and the actual C codec option combinations on Windows.
UIKit interaction and system share sheets require an iPhone and are not executed here.
"""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import hashlib
import importlib.util
import json
import os
import re
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('codec_test', ROOT/'tools/test_software_video.py')
codec=importlib.util.module_from_spec(spec); spec.loader.exec_module(codec)

def check_ui_sources():
    main=(ROOT/'ios/Main.m').read_text(encoding='utf-8')
    settings=(ROOT/'ios/Settings.m').read_text(encoding='utf-8')
    adapter=(ROOT/'ios/CarPlaySource.swift').read_text(encoding='utf-8')
    sink=(ROOT/'ios/CarLifeSink.m').read_text(encoding='utf-8')
    for marker in ('H6BottomNavigation','keyboardLayoutGuide','contentLayoutGuide','scaledFontForFont',
                   'UIActivityViewController','popoverPresentationController.sourceView','sink.running',
                   '[carplay enterBackground]','[carplay enterForeground]'):
        assert marker in main, marker
    for key in ('H6FPS','H6CRF','H6Mbps','H6AudioBuffer','H6RightHand','H6KeepAwake'):
        assert key in settings and key in main
    assert 'password' not in settings and 'certificate' not in settings and 'private.x963' not in settings
    assert '8*1024*1024' in settings and 'truncated = YES' in settings
    assert 'NSDataWritingAtomic' in settings and '[NSUUID UUID]' in settings
    assert 'H6Journal.append' in adapter and '[H6Journal append:' in sink
    assert 'idleTimerDisabled = [H6Settings integer:@"H6KeepAwake"]' in sink
    assert 'prebufferFrames = (unsigned)[H6Settings integer:@"H6AudioBuffer"]' in sink
    assert 'value.rightHandDrive = H6Settings.integer("H6RightHand") != 0' in adapter
    assert 'outputFPS = UInt32(H6Settings.integer("H6FPS"))' in adapter
    # Exercise the exact portable regular expressions used by the Objective-C journal.
    mac=r'(?i)(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}'
    ip=r'(?<![0-9])(?:[0-9]{1,3}[.]){3}[0-9]{1,3}(?![0-9])'
    assert mac in settings and ip in settings
    text='192.168.42.20:7000 AA:BB:CC:DD:EE:FF version 0.4.0 +1.23s'
    for pattern in (mac,ip): text=re.sub(pattern,'[地址已隐藏]',text)
    assert text=='[地址已隐藏]:7000 [地址已隐藏] version 0.4.0 +1.23s'

def test(ffmpeg):
    check_ui_sources()
    env=dict(os.environ); env['PATH']=str(codec.base.DEFAULT_LLVM)+os.pathsep+env.get('PATH','')
    software=Path(os.environ['TEMP'])/'H6Link-software-video/host/install'
    with tempfile.TemporaryDirectory(prefix='h6-options-') as temporary:
        work=Path(temporary); source=work/'input.h264'; output=work/'options.h264'; exe=work/'options.exe'
        subprocess.run([str(ffmpeg),'-hide_banner','-loglevel','error','-f','lavfi','-i','testsrc2=size=1280x720:rate=20',
                        '-frames:v','1','-c:v','libx264','-profile:v','high','-x264-params','bframes=0','-f','h264',str(source)],check=True)
        subprocess.run([str(codec.base.DEFAULT_LLVM/'x86_64-w64-mingw32-clang.exe'),'-O2','-Wall','-Werror',
                        '-I',str(software/'include'),str(ROOT/'ios/SoftwareVideo.c'),str(ROOT/'tools/video_options_test.c'),
                        '-L',str(software/'lib'),'-lavcodec','-lavutil','-lx264','-lwinpthread','-lbcrypt','-lole32','-luuid','-o',str(exe)],check=True)
        subprocess.run([str(exe),str(source),str(output)],env=env,check=True)
        nal=codec.nals(output.read_bytes()); sps=[n for n in nal if n[0]&31==7]
        assert len(sps)==90 and all(n[1]==66 and n[3]==31 for n in sps)
        assert not any(n[0]&31==1 for n in nal)
        trace=subprocess.run([str(ffmpeg),'-hide_banner','-loglevel','info','-i',str(output),'-c:v','copy','-bsf:v','trace_headers','-f','null','-'],capture_output=True,text=True,check=True).stderr
        time_scales=re.findall(r'time_scale\s+[01]+ = (\d+)',trace)
        assert {'20','30','40'} <= set(time_scales),set(time_scales)
        subprocess.run([str(ffmpeg),'-hide_banner','-loglevel','error','-xerror','-i',str(output),'-f','null','-'],check=True)
        # Compile the delivered 0.3.9 implementation and compare default output byte for byte.
        archive=ROOT/'dist/H6Link-0.3.9-independent-source.zip'
        with zipfile.ZipFile(archive) as z:
            for name in ('SoftwareVideo.c','SoftwareVideo.h'):
                (work/name).write_bytes(z.read('H6Link/independent/ios/'+name))
            # Use the same archived harness for both versions. Preview API coverage
            # runs separately against the current wrapper in test_software_video.py.
            runner=z.read('H6Link/independent/tools/software_video_test.c').decode('utf-8')
        (work/'software_video_test.c').write_text(runner.replace('"../ios/SoftwareVideo.h"','"SoftwareVideo.h"'))
        fixture=work/'input.packets'; data=source.read_bytes()
        fixture.write_bytes(struct.pack('<IIIII',5,1280,720,0,1)+b''.join(struct.pack('<I',len(data))+data for _ in range(5)))
        outputs=[]
        for name,cfile in [('039',work/'SoftwareVideo.c'),('current',ROOT/'ios/SoftwareVideo.c')]:
            binary=work/(name+'.exe'); target=work/(name+'.h264')
            subprocess.run([str(codec.base.DEFAULT_LLVM/'x86_64-w64-mingw32-clang.exe'),'-O2','-Wall','-Werror','-I',str(software/'include'),str(cfile),
                str(work/'software_video_test.c'),'-L',str(software/'lib'),'-lavcodec','-lavutil','-lx264','-lwinpthread','-lbcrypt','-lole32','-luuid','-o',str(binary)],check=True)
            subprocess.run([str(binary),str(fixture),str(target),'--quality'],env=env,check=True,capture_output=True)
            outputs.append(target.read_bytes())
        assert outputs[0]==outputs[1]
    report={'version':codec.base.VERSION,'codec_option_combinations':90,'baseline_all_idr_level31_and_fps_metadata':'passed',
            'independent_ffmpeg_decode':'passed','default_output_identical_to_delivered_039':'passed',
            'default_fixture_frames':5,'ui_settings_export_source_wiring':'passed','ip_mac_redaction_patterns':'passed',
            'ui_runtime_tested':False,'ios_share_sheet_tested':False,'device_tested':False,
            'codec_sha256':hashlib.sha256((ROOT/'ios/SoftwareVideo.c').read_bytes()).hexdigest()}
    (ROOT/f'dist/features-validation-{codec.base.VERSION}.json').write_text(json.dumps(report,indent=2)+'\n',encoding='utf-8')
    print(json.dumps(report,ensure_ascii=False))
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    group=parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--ffmpeg',type=Path)
    group.add_argument('--source-only',action='store_true')
    args=parser.parse_args()
    if args.source_only:
        check_ui_sources()
        report={'version':codec.base.VERSION,'ui_settings_export_source_wiring':'passed',
                'ip_mac_redaction_patterns':'passed','codec_tests':'not_run',
                'ui_runtime_tested':False,'device_tested':False}
        (ROOT/'dist').mkdir(exist_ok=True)
        (ROOT/f'dist/ui-source-validation-{codec.base.VERSION}.json').write_text(json.dumps(report,indent=2)+chr(10),encoding='utf-8')
        print(json.dumps(report))
    else: test(args.ffmpeg)
