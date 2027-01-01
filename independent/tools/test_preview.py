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
    fullscreen=(ROOT/'ios/FullscreenPreview.m').read_text(encoding='utf-8')
    preview=video.split('    private func publishPreview(')[1].split('    func setBackground(')[0]
    for marker in ('active, previewEnabled, !background','localDisplay ? 1.0 / Double(encodeRate) : 0.1',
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
                   'gesture.enabled=NO','shouldReceiveTouch:','canBePreventedByGestureRecognizer:','h6PreviewPointWithMode('):
        assert marker in view,marker
    assert '!appBackground && !stoppingConnection && chosenMode==0 && [self isRunning] && navigation.selectedPage==H6PageConnection && previewSwitch.on' in main
    assert 'appBackground=YES; [self updatePreview]' in main
    assert 'previewSwitch.on=YES' in main
    assert 'clearImage:YES' in main and 'preview.controlEnabled=enabled && carplay.previewControlReady' in main
    assert main.index('title:@"CarPlay 实时预览"')<main.index('title:@"音画与触控"')
    assert 'CarPlay.EnterFullscreen' in main and 'CarPlay.ExitFullscreen' in fullscreen
    assert 'initWithPreview:preview' in main and '[self attachInlinePreview]' in main
    assert 'preview.fillsBounds=NO' in fullscreen and 'preview.fillsBounds=NO' in main
    assert 'UIViewContentModeScaleToFill : UIViewContentModeScaleAspectFit' in view
    assert view.count('1,self.fillsBounds,&x,&y)')==1
    assert view.count('0,self.fillsBounds,&x,&y)')==1
    assert 'systemImageNamed:@"xmark"' in fullscreen and 'config.title=' not in fullscreen
    assert 'exitButton.frame=CGRectMake(content.closeX,content.closeY,content.closeSize,content.closeSize)' in fullscreen
    assert 'preview.frame=pictureRect' in fullscreen and 'preview.autoresizingMask=UIViewAutoresizingNone' in fullscreen
    assert 'exit.accessibilityLabel=@"关闭全屏"' in fullscreen
    assert 'self->closingFullscreen=NO; [self updatePreview]' in main
    assert 'if(!fullscreen || closingFullscreen) return' in main
    assert '[carplay cancelPreviewTouch]' in main
    assert 'UIModalPresentationFullScreen' in fullscreen
    assert 'prefersStatusBarHidden { return YES; }' in fullscreen
    assert 'supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }' in fullscreen
    assert 'preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationLandscapeRight; }' in fullscreen
    assert 'requestGeometryUpdateWithPreferences:' in fullscreen
    assert 'supportedInterfaceOrientationsForWindow:' in main
    assert 'prefersHomeIndicatorAutoHidden { return YES; }' in fullscreen
    assert 'UIRectEdgeNone' in fullscreen
    assert 'initWithWindowScene:(UIWindowScene *)scene' in main
    assert 'sceneWillEnterForeground:' in main and 'sceneDidEnterBackground:' in main
    assert 'sceneDidDisconnect:' in main and 'sceneDidBecomeActive:' in main
    assert 'applicationDidEnterBackground:' not in main
    build=(ROOT/'build_carplay.py').read_text(encoding='utf-8')
    assert 'UIApplicationSceneManifest' in build and 'H6SceneDelegate' in build
    assert 'Data(count: 1280 * 720 * 4)' in preview and 'width: 1280, height: 720' in preview
    assert 'CGAffineTransformMakeRotation(M_PI_2)' in fullscreen
    assert 'h6FullscreenLayout(' in fullscreen and 'safeAreaInsets' in fullscreen
    assert 'h6FullscreenContent(&layout,&content)' in fullscreen
    assert 'viewSafeAreaInsetsDidChange' in fullscreen and '[self.view setNeedsLayout]' in fullscreen
    assert 'CGRectEqualToRect(previousPreviewRect,pictureRect)' in fullscreen
    assert '[preview cancelInteraction]; previousPreviewRect=pictureRect' in fullscreen
    assert 'accessibilityPerformEscape' in fullscreen
    assert 'preview.accessibilityCustomActions=nil' in main
    assert 'canvas.bounds=' in fullscreen and 'canvas.frame=' not in fullscreen
    assert 'cancelInteraction' in fullscreen and 'CGSizeEqualToSize' in fullscreen
    assert 'H6CarPlaySource' not in fullscreen and 'H6VideoTranscoder' not in fullscreen
    paths=['ios/PreviewPixels.h','ios/PreviewGeometry.h','ios/PreviewView.h','ios/PreviewView.m','ios/SoftwareVideo.c',
           'ios/SoftwareVideo.swift','ios/CarPlaySource.h','ios/CarPlaySource.swift','ios/Main.m',
           'ios/FullscreenPreview.h','ios/FullscreenPreview.m','ios/FullscreenGeometry.h','build.py','build_carplay.py','tools/preview_test.c']
    result={'version':base.VERSION,'pixel_conversion_and_bounds':'passed','aspect_fit_coordinates_and_10000_random_cases':'passed',
            'bounded_foreground_delivery_source_checks':'passed','touch_arbitration_and_cancel_source_checks':'passed',
            'fullscreen_layout_safe_areas_and_10000_rotated_coordinates':'passed',
            'legacy_fill_mapping_and_50000_round_trips':'passed',
            'aspect_fit_safe_areas_separate_close_and_90000_offset_round_trips':'passed',
            'fullscreen_safe_area_updates_aspect_fit_and_icon_only_close_source_checks':'passed',
            'fullscreen_reparent_exit_and_lifecycle_source_checks':'passed',
            'system_landscape_request_and_window_orientation_source_checks':'passed',
            'ui_device_tested':False,'vehicle_tested':False,'preview_size':[1280,720],'preview_fps_limit':10,
            'full_resolution_odd_pixels_and_chroma_cells':'passed',
            'source_sha256':{p:hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in paths}}
    path=ROOT/f'dist/preview-validation-{base.VERSION}.json';path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf-8');print(json.dumps(result,ensure_ascii=False))
if __name__=='__main__': test()
