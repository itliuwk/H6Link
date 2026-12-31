"""Execute portable preview pixel/geometry tests and inspect UI/lifecycle wiring.
These do not run UIKit gestures, receiver HID delivery or real iPhone sessions.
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
spec=importlib.util.spec_from_file_location('h6build', ROOT/'build.py')
base=importlib.util.module_from_spec(spec); spec.loader.exec_module(base)
def test():
    env=dict(os.environ); env['PATH']=str(base.DEFAULT_LLVM)+os.pathsep+env.get('PATH','')
    software=Path(os.environ['TEMP'])/'H6Link-software-video/host/install'
    with tempfile.TemporaryDirectory(prefix='h6-preview-') as temporary:
        exe=Path(temporary)/'preview.exe'
        subprocess.run([str(base.DEFAULT_LLVM/'x86_64-w64-mingw32-clang.exe'),'-O2','-Wall','-Wextra','-Werror',
                        '-I',str(software/'include'),str(ROOT/'tools/preview_test.c'),'-L',str(software/'lib'),
                        '-lavcodec','-lavutil','-lx264','-lwinpthread','-lbcrypt','-lole32','-luuid','-o',str(exe)],check=True)
        subprocess.run([str(exe)],env=env,check=True)
    video=(ROOT/'ios/SoftwareVideo.swift').read_text(encoding='utf-8')
    source=(ROOT/'ios/CarPlaySource.swift').read_text(encoding='utf-8')
    view=(ROOT/'ios/PreviewView.m').read_text(encoding='utf-8')
    main=(ROOT/'ios/Main.m').read_text(encoding='utf-8')
    preview=video.split('    private func publishPreview(')[1].split('    func setBackground(')[0]
    for marker in ('active, previewEnabled, !background','now - lastPreview >= 0.1',
                   'previewSlots.wait(timeout: .now())','h6SoftVideoCopyPreview','CGDataProvider(data: rgba as CFData)',
                   'defer { slots.signal() }'):
        assert marker in preview,marker
    assert 'private let previewSlots = DispatchSemaphore(value: 1)' in video
    assert video.index('callback?(data)')<video.index('self.publishPreview()',video.index('callback?(data)'))
    assert 'if value { self.publishPreview(force: true) }' in video
    assert 'if !value { self.publishPreview(force: true) }' in video
    assert 'self.generation == run, self.previewEnabled, !self.background' in source
    assert 'guard touchOwner != .car else' in source
    assert 'guard touchOwner == .preview, action == 1 || action == 2' in source
    assert 'if touchOwner == .preview { releaseTouch() }' in source
    assert 'receiver.touch(x: touchX, y: touchY, down: false)' in source
    for method,end in (('enterBackground()', 'enterForeground()'),('stop()', 'reset()')):
        section=source.split('    @objc func '+method)[1].split('    '+('func ' if end=='reset()' else '@objc func ')+end)[0]
        assert 'cancelPreviewTouch()' in section or 'releaseTouch()' in section
    assert 'releaseTouch(); previewHasFrame = false' in source
    assert 'cancelPreviewTouch()' in source.split('    func touchKind(')[1].split('    private func log(')[0]
    for marker in ('UIGestureRecognizerStateCancelled','UIGestureRecognizerStateEnded','self.onTouch(3,0,0)',
                   'gesture.enabled=NO','shouldReceiveTouch:','canBePreventedByGestureRecognizer:','h6PreviewPoint('):
        assert marker in view,marker
    assert '!appBackground && chosenMode==0 && sink.running && tabs.selectedSegmentIndex==0 && previewSwitch.on' in main
    assert 'appBackground=YES; [self updatePreview]' in main
    assert 'previewSwitch.on=YES' in main
    assert 'clearImage:YES' in main and 'preview.controlEnabled=enabled && carplay.previewControlReady' in main
    assert main.index('title:@"CarPlay 实时预览"')<main.index('title:@"音画与触控"')
    paths=['ios/PreviewPixels.h','ios/PreviewGeometry.h','ios/PreviewView.h','ios/PreviewView.m','ios/SoftwareVideo.c',
           'ios/SoftwareVideo.swift','ios/CarPlaySource.h','ios/CarPlaySource.swift','ios/Main.m']
    result={'version':base.VERSION,'pixel_conversion_and_bounds':'passed','aspect_fit_coordinates_and_10000_random_cases':'passed',
            'bounded_foreground_delivery_source_checks':'passed','touch_arbitration_and_cancel_source_checks':'passed',
            'ui_device_tested':False,'vehicle_tested':False,'preview_size':[640,360],'preview_fps_limit':10,
            'source_sha256':{p:hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in paths}}
    path=ROOT/f'dist/preview-validation-{base.VERSION}.json';path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf-8');print(json.dumps(result,ensure_ascii=False))
if __name__=='__main__': test()
