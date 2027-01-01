"""Build the independent CarPlay receiver using Swift, an iOS SDK and LLVM.

Identity material is read locally from the user-provided IPA or directory.
It is bundled only in the requested IPA and never copied to the source tree.
"""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import hashlib
import json
import os
import plistlib
import subprocess
import tempfile
import zipfile
from pathlib import Path
import build as base

ROOT = base.ROOT
VENDOR = ROOT / 'vendor/tds-car-kit'
APP_FILES = ('AirPlayCredentials', 'CarPlayAudio', 'CarPlayInfo', 'CarPlayMediaSession',
             'MediaSockets', 'NativeReceiver', 'ReceiverConfiguration', 'SameDeviceProbe', 'CarPlayControlBrowser')
IDENTITY_FILES = ('certificate.p7b', 'leaf.cer', 'private.x963')
TEMP = Path(os.environ.get('TEMP', tempfile.gettempdir())) / 'H6Link-swift-build'
DEFAULT_USR = TEMP / 'toolchain/Toolchains/5.10.1+Asserts/usr'


def sources():
    return [ROOT / 'ios/CarPlaySource.swift', ROOT / 'ios/SoftwareVideo.swift', ROOT / 'ios/BackgroundAudio.swift',
            *[VENDOR / f'App/{name}.swift' for name in APP_FILES],
            *sorted((VENDOR / 'Sources/TDSCarKitCore').rglob('*.swift'))]


def identity(args):
    if args.identity_dir:
        result = {name: (args.identity_dir / name).read_bytes() for name in IDENTITY_FILES}
    else:
        with zipfile.ZipFile(args.identity_ipa) as archive:
            result = {}
            for name in IDENTITY_FILES:
                matches = [entry for entry in archive.namelist()
                           if entry.startswith('Payload/') and entry.endswith('/Identity/' + name)]
                if len(matches) != 1:
                    raise ValueError(f'Expected exactly one local identity resource {name}')
                if archive.getinfo(matches[0]).file_size > 1024 * 1024:
                    raise ValueError('Identity resource exceeds size limit')
                result[name] = archive.read(matches[0])
    if any(not value or len(value) > 1024 * 1024 for value in result.values()):
        raise ValueError('Invalid local identity resource size')
    return result


def run(command, log):
    result = subprocess.run(list(map(str, command)), cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
    log.flush()
    if result.returncode:
        raise RuntimeError(f'Build step failed with exit {result.returncode}. See {log.name}')


def build(args):
    base.validate_assets()
    credentials = identity(args)
    sdk = args.sdk.resolve()
    frontend = args.swift_frontend.resolve()
    usr = frontend.parent.parent
    destination = args.output.resolve()
    destination.parent.mkdir(parents=True, exist_ok=True)
    work = args.work.resolve()
    work.mkdir(parents=True, exist_ok=True)
    software = args.software_prefix.resolve()
    libraries = [software / 'lib' / name for name in ('libavcodec.a', 'libavutil.a', 'libx264.a')]
    if not all(path.is_file() for path in libraries):
        raise RuntimeError('Build software codecs first with python tools/build_software_video.py')
    log_path = work / 'compile.log'
    with log_path.open('w', encoding='utf-8') as log:
        obj = work / 'Receiver.o'
        print('Compiling independent Swift receiver', flush=True)
        command = [frontend, '-emit-object', '-whole-module-optimization', '-O', '-parse-as-library',
                   '-target', 'arm64-apple-ios16.4', '-sdk', sdk, '-I', sdk / 'usr/lib/swift',
                   '-resource-dir', usr / 'lib/swift', '-enable-objc-interop', '-swift-version', '5',
                   '-module-name', 'H6LinkReceiver', '-module-cache-path', work / 'module-cache',
                   '-file-prefix-map', ROOT.as_posix() + '=H6Link/independent',
                   '-import-objc-header', ROOT / 'ios/CarPlay-Bridging-Header.h',
                   '-Xcc', '-I' + str(ROOT.parent),
                   *[p.relative_to(ROOT).as_posix() for p in sources()], '-o', obj]
        (work / 'swift-command.json').write_text(json.dumps(list(map(str, command)), indent=2))
        run(command, log)
        objects = [obj]
        native = [*sorted((ROOT / 'ios').glob('*.m')), ROOT / 'ios/SoftwareVideo.c', VENDOR / 'App/DirectAccessoryTransport.m',
                  VENDOR / 'Sources/CTDSCarKitCrypto/TDSCarKitCrypto.c']
        for source in native:
            output = work / (source.stem + '.o')
            command = [args.llvm_bin / 'clang-23.exe', '-target', 'arm64-apple-ios16.4',
                       '-isysroot', sdk, '-resource-dir', usr / 'lib/swift/clang',
                       '-fblocks', '-Oz', '-Wall', '-Wextra',
                       '-ffile-prefix-map=' + str(ROOT) + '=H6Link/independent',
                       '-Wno-unused-parameter', '-Wno-unused-function', '-DH6_WITH_CARPLAY=1',
                       '-I', ROOT.parent, '-I', software / 'include', '-I', VENDOR / 'Sources/CTDSCarKitCrypto/include',
                       '-c', source.relative_to(ROOT).as_posix(), '-o', output]
            if source.suffix == '.m': command += ['-fobjc-arc']
            run(command, log)
            objects.append(output)
        binary = work / 'H6Link'
        print('Linking ARM64 executable', flush=True)
        run([args.llvm_bin / 'ld.lld.exe', '-flavor', 'darwin', '-arch', 'arm64',
             '-platform_version', 'ios', '16.4', '16.5', '-syslibroot', sdk,
             '-e', '_main', '-pie', '-headerpad', '0x4000', '-no_adhoc_codesign',
             '-L' + str(sdk / 'usr/lib/swift'), '-o', binary, *objects, *libraries,
             '-lSystem', '-lobjc', '-framework', 'Foundation', '-framework', 'UIKit',
             '-framework', 'ExternalAccessory', '-framework', 'AVFoundation',
             '-framework', 'Network', '-framework', 'Security', '-framework', 'CryptoKit',
             '-framework', 'CoreMedia', '-framework', 'CoreVideo', '-framework', 'CoreGraphics'], log)
    dependencies = base.verify_executable(binary.read_bytes())
    info = plistlib.loads(base.info_plist())
    info["UIApplicationSceneManifest"] = {
        "UIApplicationSupportsMultipleScenes": False,
        "UISceneConfigurations": {"UIWindowSceneSessionRoleApplication": [{
            "UISceneConfigurationName": "H6Link",
            "UISceneDelegateClassName": "H6SceneDelegate",
        }]},
    }
    info['NSLocalNetworkUsageDescription'] = '在本机 CarPlay 模式发现与公布接收服务，接收音画；有线模式通过 USB 本地网络连接 H6 车机。'
    info['NSBonjourServices'] += ['_airplay._tcp', '_tds-carkit._tcp', '_carplay-ctrl._tcp']
    info['UIBackgroundModes'] = ['audio']
    package = work / 'H6Link.ipa'
    with zipfile.ZipFile(package, 'w', zipfile.ZIP_DEFLATED) as archive:
        def add(name, data, executable=False):
            entry = zipfile.ZipInfo('Payload/H6Link.app/' + name)
            entry.create_system = 3
            entry.external_attr = (0o100755 if executable else 0o100644) << 16
            archive.writestr(entry, data, zipfile.ZIP_DEFLATED)
        add('H6Link', binary.read_bytes(), True)
        add('Info.plist', plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
        for name, data in credentials.items(): add('Identity/' + name, data)
        for asset in sorted((ROOT / 'assets').iterdir()):
            if asset.suffix in {'.h6v', '.png'}: add(asset.name, asset.read_bytes())
        for name in ('LICENSE', 'README.md', 'THIRD_PARTY_NOTICES.md', f'DEVICE-TEST-{base.VERSION}.md'):
            add(name, (ROOT / name).read_bytes())
        add('Licenses/tds-car-kit-LICENSE', (VENDOR / 'LICENSE').read_bytes())
        add('Licenses/tds-car-kit-NOTICES', (VENDOR / 'THIRD_PARTY_NOTICES.txt').read_bytes())
        add('Licenses/BigInt-LICENSE.md', (VENDOR / 'ThirdParty/BigInt-LICENSE.md').read_bytes())
        for name in ('COPYING.LGPLv2.1', 'COPYING.LGPLv3', 'COPYING.GPLv2', 'COPYING.GPLv3'):
            add('Licenses/FFmpeg-' + name, (ROOT / 'vendor/software-video/ffmpeg' / name).read_bytes())
        add('Licenses/x264-COPYING', (ROOT / 'vendor/software-video/x264/COPYING').read_bytes())
        add('Licenses/software-video-SOURCES.json', (ROOT / 'vendor/software-video/SOURCES.json').read_bytes())
    with zipfile.ZipFile(package) as archive:
        assert archive.testzip() is None
        assert len(archive.namelist()) == len(set(archive.namelist()))
        for name in IDENTITY_FILES: assert archive.read('Payload/H6Link.app/Identity/' + name) == credentials[name]
    destination.write_bytes(package.read_bytes())
    report = {'version': base.VERSION, 'build': base.BUILD, 'bundle_id': base.BUNDLE,
              'ipa': destination.name, 'sha256': hashlib.sha256(destination.read_bytes()).hexdigest(),
              'runtime_dependencies': dependencies, 'device_tested': False,
              'carplay_input_implemented': True, 'audio_output_implemented': True,
              'audio_output': 'direct PCM relay; independent serial worker; bounded ingress; 20ms paced TCP; adaptive delivery-gap target capped at 750ms; 2s bounded ring; group-safe startup and trimming',
              'audio_stability_device_tested': False,
              'wired_audio_session': 'single connection owner; no per-stream muted engines or session deactivation; interruption permission and bounded graph recovery',
              'audio_diagnostics': 'stream types and lifetime; idle input; decoded frame/nonzero/peak counts; mixed PCM signal on actual USB writes or local submissions; no audio content retained',
              'connection_modes': {'default': 'wired', 'choices': ['wired', 'local'],
                                   'switch': 'explicit stop and completed receiver/audio teardown required'},
              'local_display': 'decode-only 1280x720 HD RGBA; configured 10/15/20 fps cap; foreground inline and fullscreen touch',
              'local_audio': 'single AVAudioEngine; mixer and render completion pacing; 3x20ms buffers; mixable speaker-capable session prepared before CarPlay; override only self CarAudio/AirPlay routes, max 3 requests >=2s apart; block feedback while remote; preserve nonremote routes; route/render/signal records in copied summary',
              'local_mode_device_tested': False,
              'local_connection_recovery': 'Wi-Fi IPv4 request; 20s TCP timeout then one loopback retry without Wi-Fi handoff; 45s final deadline; explicit stop still required',
              'local_black_screen_fix_device_confirmed': False,
              'local_video_user_confirmed_in_version': '0.4.11',
              'local_discovery': 'local mode restores upstream AirPlay/TDS Bonjour publication and observation-only CarPlay control browsing; wired mode keeps discovery disabled',
              'local_connection_diagnostics': 'bounded session request sequence/ACK receipt counts, Bonjour browser state and listener/connection waiting errors; no credentials or nearby endpoint names',
              'steering_media_keys': 'CarLife SEEK_ADD/SEEK_SUB to separate CarPlay Consumer HID next/previous press and release',
              'media_keys_device_tested': False,
              'video_output': 'CPU FFmpeg H.264 decode and x264 Baseline 3.1 all-IDR encode, 1280x720, configurable 10/15/20 fps, CRF18-26, VBV6-14Mbps',
              'software_libraries_sha256': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in libraries},
              'software_build': json.loads((software.parent / 'build.json').read_text()),
              'background_audio_mode': True, 'background_device_tested': False,
              'microphone_input_implemented': False,
              'interactive_preview': '1280x720 HD RGBA, up to 10 fps, foreground connection page only, one pending image, single touch',
              'preview_device_tested': False,
              'fullscreen_preview': 'system landscape scene-backed window; full 1280x720 aspect-fit image inside landscape safe area; uniform touch scaling; 56pt separate left control rail avoids clock/dock overlap; icon-only 44pt close; safe-area changes relayout and cancel touch; hidden status bar and auto-hidden home indicator; inline aspect-fit restored on exit; rotated canvas fallback',
              'previous_release_user_feedback': {'version': '0.4.16', 'status': 'user reported all self-tested functions working; current navigation update not device tested'},
              'navigation': {'pages': ['connection', 'settings', 'diagnostics'], 'position': 'floating bottom',
                             'head_unit_page_removed': True, 'material': 'runtime public UIGlassEffect regular on iOS 26+; system thin material fallback',
                             'selection': 'one custom mint capsule; transparent button backgrounds in all states; accessibility selected trait retained',
                             'accessibility': 'opaque reduce-transparency fallback; reduced-motion selection; contrast and dynamic type; selected button traits',
                             'layout': 'keyboard guide bottom anchor; content and indicator insets reserve bar height; three retained scroll pages'},
              'navigation_device_tested': False,
              'fullscreen_device_tested': False,
              'wifi_credentials': 'iOS Keychain generic password record, device-only while unlocked, no cloud sync; atomic draft and up to 64 saved SSID/password/channel profiles',
              'wifi_saved_profiles': 'explicit save; exact case-sensitive SSID overwrite or append; tap to fill; delete; legacy single-network migration; no passwords in list metadata',
              'wifi_profiles_device_tested': False,
              'startup_auto_connect': 'default off, once per cold process activation, no repeat after manual stop or failure',
              'credentials_device_tested': False,
              'identity': 'local user-provided material bundled only in this IPA',
              'upstream_commit': 'd383a1b3b89b6af61a4f4ef7a9bce60a77a05055',
              'source_sha256': {p.relative_to(ROOT.parent).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
                                for p in [*sources(), *native, *sorted((ROOT / 'ios').glob('*.h')), *sorted((ROOT / 'ios').glob('*.inc')),
                                          *sorted(base.OUTPUT_CORE.glob('*.h')),
                                          VENDOR / 'App/DirectAccessoryTransport.h',
                                          VENDOR / 'Sources/CTDSCarKitCrypto/include/TDSCarKitCrypto.h',
                                          ROOT / 'build.py', ROOT / 'build_carplay.py', ROOT / 'tools/build_software_video.py',
                                          ROOT / 'assets/manifest.json',
                                          *sorted(p for p in (ROOT / 'vendor/software-video').rglob('*') if p.is_file())]}}
    destination.with_suffix('.build.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + chr(10), encoding='utf-8')
    print(destination)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sdk', type=Path, default=TEMP / 'iPhoneOS16.5.sdk')
    parser.add_argument('--swift-frontend', type=Path, default=DEFAULT_USR / 'bin/swift-frontend.exe')
    parser.add_argument('--llvm-bin', type=Path, default=base.DEFAULT_LLVM)
    parser.add_argument('--software-prefix', type=Path, default=TEMP.parent / 'H6Link-software-video/ios/install')
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument('--identity-ipa', type=Path)
    group.add_argument('--identity-dir', type=Path)
    parser.add_argument('--work', type=Path, default=TEMP / 'receiver-build')
    parser.add_argument('--output', type=Path, default=ROOT / f'dist/H6Link-{base.VERSION}-carplay-unsigned.ipa')
    build(parser.parse_args())
