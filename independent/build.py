"""Build standalone H6Link iOS without a host IPA or Apple SDK."""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import hashlib
import json
import plistlib
import re
import struct
import subprocess
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUTPUT_CORE = ROOT.parent / 'CarLifeOutput'
VERSION_HEADER = (ROOT / 'ios/Version.h').read_text(encoding='utf-8')
VERSION = re.search(r'#define H6_VERSION "([^"]+)"', VERSION_HEADER).group(1)
BUILD = re.search(r'#define H6_BUILD "([^"]+)"', VERSION_HEADER).group(1)
BUNDLE = 'org.h6link.independent'
DEFAULT_LLVM = Path.home() / 'AppData/Local/Temp/H6Link-llvm-mingw-20261215/llvm-mingw-20261215-ucrt-x86_64/bin'

SYSTEM = '''_DNSServiceRefDeallocate _DNSServiceRegister _DNSServiceSetDispatchQueue
__NSConcreteGlobalBlock __NSConcreteStackBlock ___error ___stack_chk_fail ___stack_chk_guard
__dispatch_main_q _accept _bind _bzero _close _dispatch_async _fcntl _freeifaddrs _getifaddrs
_if_nametoindex _listen _memcmp _memcpy _memset _recv _send _setsockopt _socket _strcmp dyld_stub_binder'''
OBJC = '''_OBJC_CLASS_$_NSObject _OBJC_METACLASS_$_NSObject __objc_empty_cache
_objc_alloc _objc_autoreleaseReturnValue _objc_claimAutoreleasedReturnValue _objc_msgSend _objc_msgSendSuper2
_objc_release _objc_retain _objc_retainAutoreleaseReturnValue _objc_retainAutoreleasedReturnValue
_objc_storeStrong _objc_setProperty_nonatomic _objc_unsafeClaimAutoreleasedReturnValue _objc_autoreleasePoolPush _objc_autoreleasePoolPop'''
FOUNDATION = 'NSBundle NSData NSMutableArray NSMutableData NSProcessInfo NSString NSRunLoop NSTimer'
UIKIT = 'UIApplication UIButton UIColor UIFont UILabel UITextView UIViewController UIWindow UIScreen UIPasteboard'


def link_stubs(work):
    framework = '/System/Library/Frameworks/{0}.framework/{0}'
    imports = {
        '/usr/lib/libSystem.B.dylib': SYSTEM.split(),
        '/usr/lib/libobjc.A.dylib': OBJC.split(),
        framework.format('CoreFoundation'): ['___CFConstantStringClassReference'],
        framework.format('Foundation'): ['_NSRunLoopCommonModes'] + ['_OBJC_CLASS_$_' + name for name in FOUNDATION.split()],
        framework.format('UIKit'): ['_UIApplicationMain', '_OBJC_METACLASS_$_UIViewController'] + ['_OBJC_CLASS_$_' + name for name in UIKIT.split()],
    }
    for index, (library, symbols) in enumerate(imports.items()):
        path = work / f'lib{index}.tbd'
        path.write_text(f'''--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios ]
install-name: '{library}'
exports:
  - targets: [ arm64-ios ]
    symbols: [ {', '.join(symbols)} ]
...
''', encoding='ascii')
        yield path


def run(tools, tool, *args):
    subprocess.run([str(tools / (tool + '.exe')), *map(str, args)], check=True)


def validate_assets():
    manifest = json.loads((ROOT / 'assets/manifest.json').read_text())
    for name in ('test-blue.h6v', 'test-orange.h6v'):
        data = (ROOT / 'assets' / name).read_bytes()
        if hashlib.sha256(data).hexdigest() != manifest[name]['sha256']:
            raise ValueError(f'Asset checksum mismatch: {name}')
        if data[:20] != b'H6V1' + struct.pack('>IIII', 1280, 720, 10, 10):
            raise ValueError(f'Unexpected asset header: {name}')
        cursor = 20
        for _ in range(10):
            length, = struct.unpack_from('>I', data, cursor)
            cursor += 4
            if not 0 < length <= 2097152 or cursor + length > len(data):
                raise ValueError(f'Invalid access unit: {name}')
            cursor += length
        if cursor != len(data):
            raise ValueError(f'Trailing asset bytes: {name}')


def info_plist():
    return plistlib.dumps({
        'CFBundleDevelopmentRegion': 'zh_CN', 'CFBundleDisplayName': 'H6Link',
        'CFBundleExecutable': 'H6Link', 'CFBundleIdentifier': BUNDLE,
        'CFBundleInfoDictionaryVersion': '6.0', 'CFBundleName': 'H6Link',
        'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': VERSION,
        'CFBundleSupportedPlatforms': ['iPhoneOS'],
        'CFBundleVersion': BUILD, 'MinimumOSVersion': '16.4',
        'LSRequiresIPhoneOS': True, 'UIDeviceFamily': [1],
        'UIRequiredDeviceCapabilities': ['arm64'],
        'UISupportedInterfaceOrientations': ['UIInterfaceOrientationPortrait', 'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight'],
        'UIViewControllerBasedStatusBarAppearance': True,
        'UILaunchScreen': {}, 'UIRequiresFullScreen': True,
        'CFBundleIcons': {'CFBundlePrimaryIcon': {'CFBundleIconFiles': ['H6Icon60'], 'UIPrerenderedIcon': False}},
        'NSLocalNetworkUsageDescription': '通过 USB 本地网络连接 H6 车机并发送测试画面。',
        'NSBonjourServices': ['_http._tcp'],
        'UISupportedExternalAccessoryProtocols': ['com.baidu.CarLifeVehicleProtocol'],
    }, fmt=plistlib.FMT_BINARY)


def verify_executable(data):
    if struct.unpack_from('<4I', data) != (0xfeedfacf, 0x100000c, 0, 2):
        raise ValueError('Expected an ARM64 Mach-O executable')
    count, commands_size = struct.unpack_from('<2I', data, 16)
    position = 32
    dependencies = []
    entry = None
    for _ in range(count):
        command, length = struct.unpack_from('<2I', data, position)
        if length < 8 or position + length > 32 + commands_size:
            raise ValueError('Malformed Mach-O load command')
        if command == 0xc:
            name_offset, = struct.unpack_from('<I', data, position + 8)
            dependencies.append(data[position + name_offset:position + length].split(b'\0')[0].decode())
        if command == 0x80000028:
            entry, = struct.unpack_from('<Q', data, position + 8)
        if command == 0x1d:
            raise ValueError('Expected an unsigned executable')
        position += length
    if position != 32 + commands_size or not entry or entry >= len(data):
        raise ValueError('Executable entry or load commands are invalid')
    if not dependencies or any(not name.startswith(('/System/Library/', '/usr/lib/')) for name in dependencies):
        raise ValueError(f'Unexpected runtime dependencies: {dependencies}')
    if b'8787' in data or b'connection.json' in data or b'CarMode' in data:
        raise ValueError('Unexpected legacy host reference')
    return dependencies


def build(tools, destination):
    validate_assets()
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as temporary:
        work = Path(temporary)
        objects = []
        for source in sorted((ROOT / 'ios').glob('*.m')):
            obj = work / (source.stem + '.o')
            run(tools, 'clang-23', '-target', 'arm64-apple-ios16.4', '-fblocks', '-fobjc-arc',
                '-fno-objc-constant-literals', '-nostdinc', '-Oz', '-Wall', '-Wextra',
                '-Wno-unused-parameter', '-Wno-unused-function', '-Werror', '-I', OUTPUT_CORE.parent,
                '-c', source, '-o', obj)
            objects.append(obj)
        binary = work / 'H6Link'
        run(tools, 'ld.lld', '-flavor', 'darwin', '-arch', 'arm64', '-platform_version', 'ios', '16.4', '16.4',
            '-e', '_main', '-pie', '-headerpad', '0x4000', '-no_adhoc_codesign', '-o', binary,
            *objects, *link_stubs(work))
        dependencies = verify_executable(binary.read_bytes())
        package = work / 'H6Link.ipa'
        with zipfile.ZipFile(package, 'w', zipfile.ZIP_DEFLATED) as archive:
            def add(name, data, executable=False):
                entry = zipfile.ZipInfo('Payload/H6Link.app/' + name)
                entry.create_system = 3
                entry.external_attr = (0o100755 if executable else 0o100644) << 16
                archive.writestr(entry, data, zipfile.ZIP_DEFLATED)
            add('H6Link', binary.read_bytes(), True)
            add('Info.plist', info_plist())
            for asset in sorted((ROOT / 'assets').iterdir()):
                if asset.suffix in {'.h6v', '.png'}: add(asset.name, asset.read_bytes())
            add('LICENSE', (ROOT / 'LICENSE').read_bytes())
            add('README.md', (ROOT / 'README.md').read_bytes())
            for source in sorted((ROOT / 'ios').iterdir()):
                if source.is_file(): add('H6LinkSource/ios/' + source.name, source.read_bytes())
            for source in sorted(OUTPUT_CORE.glob('*.h')):
                add('H6LinkSource/CarLifeOutput/' + source.name, source.read_bytes())
            add('H6LinkSource/build.py', Path(__file__).read_bytes())
            add('H6LinkSource/tools/generate_test_assets.py', (ROOT / 'tools/generate_test_assets.py').read_bytes())
            add('H6LinkSource/assets/manifest.json', (ROOT / 'assets/manifest.json').read_bytes())
        with zipfile.ZipFile(package) as archive:
            if archive.testzip() is not None or len(archive.namelist()) != len(set(archive.namelist())):
                raise ValueError('IPA archive validation failed')
            info = plistlib.loads(archive.read('Payload/H6Link.app/Info.plist'))
            assert info['CFBundleIdentifier'] == BUNDLE
        package.replace(destination)
    report = {'version': VERSION, 'build': BUILD, 'bundle_id': BUNDLE, 'ipa': destination.name,
              'sha256': hashlib.sha256(destination.read_bytes()).hexdigest(),
              'runtime_dependencies': dependencies, 'device_tested': False,
              'carplay_input_implemented': False, 'audio_output_implemented': False}
    report['source_sha256'] = {
        str(path.relative_to(ROOT.parent)).replace('\\', '/'): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in [*sorted((ROOT / 'ios').glob('*')), *sorted(OUTPUT_CORE.glob('*.h')), Path(__file__)]
        if path.is_file()
    }
    destination.with_suffix('.build.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(destination)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--llvm-bin', type=Path, default=DEFAULT_LLVM)
    parser.add_argument('--output', type=Path, default=ROOT / 'dist' / f'H6Link-{VERSION}-independent-unsigned.ipa')
    args = parser.parse_args()
    build(args.llvm_bin.resolve(), args.output.resolve())
