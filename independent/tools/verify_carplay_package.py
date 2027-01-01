"""Check the unsigned IPA, build report and source archive without printing credentials."""
# SPDX-License-Identifier: GPL-3.0-or-later
import hashlib
import importlib.util
import json
import plistlib
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('h6build', ROOT / 'build.py')
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)


def verify():
    ipa = ROOT / f'dist/H6Link-{base.VERSION}-carplay-unsigned.ipa'
    source = ROOT / f'dist/H6Link-{base.VERSION}-independent-source.zip'
    report = json.loads(ipa.with_suffix('.build.json').read_text(encoding='utf-8'))
    assert report['sha256'] == hashlib.sha256(ipa.read_bytes()).hexdigest()
    assert report['version'] == base.VERSION and report['build'] == base.BUILD
    assert report['carplay_input_implemented'] and report['audio_output_implemented']
    assert report['device_tested'] is False
    assert report['audio_stability_device_tested'] is False
    assert 'independent serial worker' in report['audio_output']
    assert 'adaptive delivery-gap' in report['audio_output']
    assert 'render completion pacing' in report['local_audio']
    assert 'system landscape' in report['fullscreen_preview']
    assert report['connection_modes']['default']=='wired'
    assert report['connection_modes']['choices']==['wired','local']
    assert report['local_mode_device_tested'] is False and 'decode-only' in report['local_display']
    assert '3x20ms' in report['local_audio']
    assert 'one loopback retry' in report['local_connection_recovery']
    assert report['local_black_screen_fix_device_confirmed'] is False
    assert 'observation-only' in report['local_discovery']
    assert 'ACK receipt' in report['local_connection_diagnostics']
    for name in ('AudioOutput.h', 'AudioOutput.m'):
        assert 'independent/ios/' + name in report['source_sha256']
    prefix = 'Payload/H6Link.app/'
    with zipfile.ZipFile(ipa) as archive:
        assert archive.testzip() is None
        assert len(archive.namelist()) == len(set(archive.namelist()))
        executable = archive.read(prefix + 'H6Link')
        dependencies = base.verify_executable(executable)
        assert dependencies == report['runtime_dependencies']
        for library in ('libswiftCore.dylib', 'CryptoKit', 'Network', 'AVFAudio',
                        'CoreMedia', 'CoreVideo'):
            assert any(library in name for name in dependencies)
        assert not any('VideoToolbox' in name or 'CoreImage' in name for name in dependencies)
        for marker in (b'H6CarPlaySource', b'ACCTransportClient', b'Native RTSP listener',
                       b'Decoded PCM is routed to H6 audio output',
                       b'H6AudioOutput', b'H6Link.audioOutput', b'Audio decoded health:',
                       b'Audio SETUP completed in',
                       b'Audio stream state: active=', b'Audio input idle:', b'Audio stream stopped:',
                       b'Receiver pairing identity ready; Bonjour advertising'):
            assert marker in executable, marker
        assert b'Preparing optional background audio on its own queue' not in executable
        assert 'single connection owner' in report['wired_audio_session']
        assert 'independent/ios/AudioSignal.h' in report['source_sha256']
        for marker in ('纯软件视频转换已启用', '进入后台，继续使用纯软件视频转换',
                       '音频缓冲耗尽', '软件视频输入', '版本请求未匹配',
                       '诊断与导出', '导出诊断文件', '音频预缓冲'):
            assert marker.encode('utf-8') in executable or marker.encode('utf-16le') in executable, marker
        info = plistlib.loads(archive.read(prefix + 'Info.plist'))
        assert info['CFBundleIdentifier'] == base.BUNDLE
        assert info['CFBundleShortVersionString'] == base.VERSION
        assert info['CFBundleVersion'] == base.BUILD
        scene=info['UIApplicationSceneManifest']
        assert scene['UIApplicationSupportsMultipleScenes'] is False
        assert scene['UISceneConfigurations']['UIWindowSceneSessionRoleApplication'][0]['UISceneDelegateClassName']=='H6SceneDelegate'
        assert b'H6SceneDelegate' in executable
        assert {'_airplay._tcp', '_tds-carkit._tcp', '_carplay-ctrl._tcp'} <= set(info['NSBonjourServices'])
        assert info['MinimumOSVersion'] == '16.4'
        assert info['UIBackgroundModes'] == ['audio']
        assert {'UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'} <= set(info['UISupportedInterfaceOrientations'])
        assert info['UIViewControllerBasedStatusBarAppearance'] is True
        for marker in (b'requestGeometryUpdateWithPreferences:errorHandler:', b'supportedInterfaceOrientationsForWindow:', b'preferredScreenEdgesDeferringSystemGestures'):
            assert marker in executable, marker
        assert report['background_audio_mode'] and report['background_device_tested'] is False
        assert 'ios/SoftwareVideo.swift' in '\n'.join(report['source_sha256'])
        assert 'ios/SoftwareVideo.c' in '\n'.join(report['source_sha256'])
        assert 'ios/CarPlayVideo.swift' not in '\n'.join(report['source_sha256'])
        for marker in (b'yuvj420p', b'unsupported decoded image', b'format=%s range=%s',
                       b'superfast CRF%d VBV%dMbps limited matrix='):
            assert marker in executable, marker
        assert 'independent/ios/Settings.m' in report['source_sha256']
        assert 'independent/ios/HeadUnitInfo.h' in report['source_sha256']
        assert report['navigation_device_tested'] is False
        assert report['navigation']['pages']==['connection','settings','diagnostics']
        assert report['navigation']['position']=='floating bottom'
        assert report['navigation']['head_unit_page_removed'] is True
        for name in ('BottomNavigation.h','BottomNavigation.m'):
            assert 'independent/ios/'+name in report['source_sha256']
        for marker in (b'H6BottomNavigation',b'H6Navigation.Bottom',b'H6Navigation.Connection',
                       b'H6Navigation.Settings',b'H6Navigation.Diagnostics',b'UIGlassEffect',b'effectWithStyle:'):
            assert marker in executable,marker
        assert b'_OBJC_CLASS_$_UIGlassEffect' not in executable
        for marker in ('我的车机','HeadUnit.'):
            assert marker.encode('utf-8') not in executable and marker.encode('utf-16le') not in executable,marker
        for name in ('PreviewView.m','PreviewView.h','PreviewGeometry.h','PreviewPixels.h'):
            assert 'independent/ios/'+name in report['source_sha256']
        assert report['preview_device_tested'] is False and '1280x720' in report['interactive_preview']
        assert report['fullscreen_device_tested'] is False
        for name in ('FullscreenPreview.m','FullscreenPreview.h','FullscreenGeometry.h'):
            assert 'independent/ios/'+name in report['source_sha256']
        for marker in (b'H6FullscreenPreview',b'CarPlay.EnterFullscreen',b'CarPlay.ExitFullscreen'):
            assert marker in executable,marker
        for name in ('ConnectionMode.h','LocalAudioClock.h'):
            assert 'independent/ios/'+name in report['source_sha256']
        for marker in (b'H6DisplayMode',b'initForLocalPlayback',b'stopWithCompletion:',b'h6SoftVideoPrepareDisplay'):
            assert marker in executable,marker
        for marker in (b'CarPlay control TCP timeout', b'loopback; no Wi-Fi handoff', b'Session endpoint route='):
            assert marker in executable,marker
        for marker in (b'CarPlay control discovery ready', b'Session request link ACK:', b'Session request receipts:',
                       b'Native RTSP listener waiting:', b'Control TCP accepted;'):
            assert marker in executable, marker
        assert 'independent/vendor/tds-car-kit/App/CarPlayControlBrowser.swift' in report['source_sha256']
        for marker in ('本机 CarPlay','连接模式','本机声音输出已启用'):
            assert marker.encode('utf-8') in executable or marker.encode('utf-16le') in executable,marker
        for marker in ('横屏全屏','退出全屏'):
            assert marker.encode('utf-8') in executable or marker.encode('utf-16le') in executable,marker
        for marker in (b'setFillsBounds:',b'startLocalWithPrebufferFrames:completion:',b'ensureLocalRoute:',b'overrideOutputAudioPort:'):
            assert marker in executable,marker
        for marker in ('本机输出误入 CarPlay/AirPlay','本机渲染完成','关闭全屏','全屏等比例画面'):
            assert marker.encode('utf-8') in executable or marker.encode('utf-16le') in executable,marker
        assert 'independent/ios/LocalAudioRoute.h' in report['source_sha256']
        assert 'max 3 requests >=2s apart' in report['local_audio']
        assert 'icon-only 44pt close' in report['fullscreen_preview']
        assert 'aspect-fit image inside landscape safe area' in report['fullscreen_preview']
        assert '56pt separate left control rail' in report['fullscreen_preview']
        assert b'viewSafeAreaInsetsDidChange' in executable
        assert report['credentials_device_tested'] is False
        assert report['wifi_profiles_device_tested'] is False
        assert 'SSID overwrite or append' in report['wifi_saved_profiles']
        for marker in (b'H6WiFi.SavedProfiles',b'H6WiFi.FillProfile',b'H6WiFi.DeleteProfile',
                       b'savedNetworksWithError:',b'profileForSSID:error:',b'removeSSID:error:'):
            assert marker in executable,marker
        assert 'Keychain' in report['wifi_credentials'] and 'once per cold' in report['startup_auto_connect']
        for name in ('WiFiCredentials.m','WiFiCredentials.h','LaunchPolicy.h'):
            assert 'independent/ios/'+name in report['source_sha256']
        for marker in (b'H6WiFiCredentials',b'SecItemCopyMatching',b'SecItemUpdate',b'SecItemAdd',b'H6AutoConnect'):
            assert marker in executable,marker
        for marker in ('保存 Wi-Fi','已保存的 Wi-Fi','点击填入','启动时自动开始连接'):
            assert marker.encode('utf-8') in executable or marker.encode('utf-16le') in executable,marker
        for marker in (b'H6Settings',b'H6Journal',b'UIActivityViewController',b'UIScrollView',b'UIStackView',b'H6PreviewView',b'h6SoftVideoCopyPreview',b'previewTouchAction:x:y:'):
            assert marker in executable,marker
        assert 'ios/BackgroundAudio.swift' in '\n'.join(report['source_sha256'])
        assert 'independent/ios/MediaKeys.h' in report['source_sha256']
        assert report['media_keys_device_tested'] is False
        for marker in (b'H6Link Media Keys', b'Media key sent:', b'Media key dropped:', b'hardKey:'):
            assert marker in executable, marker
        assert 'independent/ios/VideoRecovery.h' in report['source_sha256']
        credentials = [archive.read(prefix + 'Identity/' + name)
                       for name in ('certificate.p7b', 'leaf.cer', 'private.x963')]
        assert all(credentials)
        assert len(credentials[2]) == 97
        for name in ('LICENSE', 'THIRD_PARTY_NOTICES.md', 'Licenses/BigInt-LICENSE.md',
                     'Licenses/x264-COPYING', 'Licenses/FFmpeg-COPYING.LGPLv2.1',
                     'Licenses/software-video-SOURCES.json'):
            assert archive.read(prefix + name)
        for name in ('README.md', 'THIRD_PARTY_NOTICES.md', f'DEVICE-TEST-{base.VERSION}.md'):
            assert archive.read(prefix + name) == (ROOT / name).read_bytes(), name
    for name, expected in report['source_sha256'].items():
        assert hashlib.sha256((ROOT.parent / name).read_bytes()).hexdigest() == expected, name
    with zipfile.ZipFile(source) as archive:
        assert archive.testzip() is None
        assert archive.read('H6Link/independent/build-reports/' + ipa.with_suffix('.build.json').name) == ipa.with_suffix('.build.json').read_bytes()
        for name in archive.namelist():
            path = Path(name)
            assert 'Identity' not in path.parts and '.local' not in path.parts
            assert path.suffix.lower() not in {'.ipa', '.x963', '.p7b', '.cer', '.p12', '.mobileprovision', '.o'}
            content = archive.read(name)
            assert not any(secret in content for secret in credentials), 'Identity leaked into source archive'
        for name in report['source_sha256']:
            assert hashlib.sha256(archive.read('H6Link/' + name)).hexdigest() == report['source_sha256'][name], name
    result = {'version': base.VERSION, 'ipa_sha256': report['sha256'],
              'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
              'macho_and_system_dependencies': 'passed', 'bundle_and_receiver_markers': 'passed',
              'source_matches_build': 'passed', 'source_identity_exclusion': 'passed',
              'cpu_codec_and_audio_background_declaration': 'passed',
              'independent_audio_worker_markers_and_sources': 'passed',
              'local_mode_ui_output_routing_and_teardown_markers': 'passed',
              'bounded_remote_route_recovery_and_summary_markers': 'passed',
              'fullscreen_aspect_fit_safe_area_and_icon_only_close_markers': 'passed',
              'software_video_markers_and_licenses': 'passed',
              'settings_ui_export_and_vehicle_markers': 'passed',
              'bottom_glass_navigation_three_pages_and_removed_vehicle_page': 'passed',
              'interactive_preview_markers_and_sources': 'passed',
              'wifi_keychain_and_startup_policy_markers': 'passed',
              'embedded_release_documentation': 'passed',
              'device_tested': False}
    (ROOT / f'dist/package-validation-{base.VERSION}.json').write_text(
        json.dumps(result, indent=2) + chr(10), encoding='utf-8')
    print(json.dumps(result, ensure_ascii=False))


if __name__ == '__main__':
    verify()
