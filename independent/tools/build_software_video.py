"""Build the pinned software H.264 decoder and encoder outside the source tree."""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import hashlib
import importlib.util
import json
import os
import shlex
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEMP = Path(os.environ.get('TEMP', tempfile.gettempdir()))
SOURCE = ROOT / 'vendor/software-video'
WORK = TEMP / 'H6Link-software-video'
SDK = TEMP / 'H6Link-swift-build/iPhoneOS16.5.sdk'
USR = TEMP / 'H6Link-swift-build/toolchain/Toolchains/5.10.1+Asserts/usr'
spec = importlib.util.spec_from_file_location('h6build', ROOT / 'build.py')
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)

def posix(path):
    text = Path(path).resolve().as_posix()
    return '/' + text[0].lower() + text[2:] if len(text) > 1 and text[1] == ':' else text


def write_report(host=False):
    target = WORK / ('host' if host else 'ios')
    prefix = target / 'install'
    libraries = [prefix / 'lib' / name for name in ('libx264.a', 'libavcodec.a', 'libavutil.a')]
    configuration_files = ['x264/config.h', 'x264/x264_config.h', 'ffmpeg/config.h',
                           'ffmpeg/config_components.h', 'build.sh']
    report = {'platform': 'windows-x86_64' if host else 'ios-arm64',
              'libraries': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in libraries},
              'build_commands': (target / 'build.sh').read_text(),
              'configuration': {name: (target / name).read_text() for name in configuration_files}}
    config = report['configuration']['ffmpeg/config.h']
    assert '#define CONFIG_VIDEOTOOLBOX 0' in config
    assert '#define CONFIG_COREIMAGE 0' in config
    components = report['configuration']['ffmpeg/config_components.h']
    assert '#define CONFIG_H264_DECODER 1' in components
    assert '#define CONFIG_H264_VIDEOTOOLBOX_HWACCEL 0' in components
    (target / 'build.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps({'platform': report['platform'], 'libraries': report['libraries']}))
    return prefix

def build(host=False):
    target = WORK / ('host' if host else 'ios')
    target.mkdir(parents=True, exist_ok=True)
    tools = base.DEFAULT_LLVM
    compiler = tools / ('x86_64-w64-mingw32-clang.exe' if host else 'clang-23.exe')
    flags = '-O3 -fno-strict-aliasing'
    ldflags = ''
    arch = 'x86_64' if host else 'aarch64'
    system = 'mingw32' if host else 'darwin'
    if not host:
        flags += ' -target arm64-apple-ios16.4 -isysroot ' + posix(SDK)
        flags += ' -resource-dir ' + posix(USR / 'lib/swift/clang')
        linker = target / 'ld64.lld.exe'
        shutil.copy2(tools / 'ld.lld.exe', linker)
        ldflags = flags + ' -fuse-ld=' + posix(linker) + ' -Wl,-platform_version,ios,16.4,16.5'
    make = WORK / 'make/usr/bin/make.exe'
    if not make.exists():
        raise RuntimeError('GNU make is required. See BUILD-CARPLAY.md.')
    prefix = target / 'install'
    lines = ['set -e', 'export PATH=' + shlex.quote(posix(make.parent)) + ':' +
             shlex.quote(posix(tools)) + ':"$PATH"']
    for library in ('x264', 'ffmpeg'):
        directory = target / library
        directory.mkdir(exist_ok=True)
        lines.append('cd ' + shlex.quote(posix(directory)))
        if library == 'x264':
            options = ['--host=' + ('x86_64-w64-mingw32' if host else 'aarch64-apple-darwin'),
                       '--enable-static', '--disable-cli', '--disable-opencl', '--bit-depth=8',
                       '--chroma-format=420', '--enable-pic', '--disable-avs', '--disable-lavf',
                       '--disable-swscale', '--disable-ffms', '--disable-gpac', '--disable-lsmash',
                       '--extra-cflags=' + flags, '--extra-asflags=' + flags, '--extra-ldflags=' + ldflags]
            if host: options += ['--disable-asm', '--disable-win32thread']
            env = 'CC=' + shlex.quote(posix(compiler)) + ' AR=' + shlex.quote(posix(tools / 'llvm-ar.exe'))
            env += ' RANLIB=' + shlex.quote(posix(tools / 'x86_64-w64-mingw32-ranlib.exe'))
        else:
            options = ['--enable-cross-compile', '--target-os=' + system, '--arch=' + arch,
                       '--cc=' + posix(compiler), '--ld=' + posix(compiler),
                       '--host-cc=' + posix(tools / 'x86_64-w64-mingw32-clang.exe'),
                       '--ar=' + posix(tools / 'llvm-ar.exe'),
                       '--ranlib=' + posix(tools / 'x86_64-w64-mingw32-ranlib.exe'),
                       '--nm=' + posix(tools / 'llvm-nm.exe'),
                       '--disable-autodetect', '--disable-everything', '--disable-programs',
                       '--disable-doc', '--disable-network', '--disable-avformat', '--disable-avdevice',
                       '--disable-avfilter', '--disable-swresample', '--disable-swscale', '--disable-postproc',
                       '--enable-decoder=h264', '--enable-parser=h264', '--enable-static', '--disable-shared',
                       '--enable-pic', '--disable-debug', '--extra-cflags=' + flags,
                       '--extra-ldflags=' + ldflags]
            if host: options += ['--disable-asm']
            env = ''
        options += ['--prefix=' + posix(prefix)]
        configure = 'bash ' + shlex.quote(posix(SOURCE / library / 'configure'))
        lines.append(env + ' ' + configure + ' ' + shlex.join(options))
        lines += ['make -j4', 'make install']
    script = target / 'build.sh'
    script.write_text('\n'.join(lines) + '\n', encoding='utf-8', newline='\n')
    log = target / 'build.log'
    with log.open('w') as output:
        result = subprocess.run(['C:/Program Files/Git/bin/bash.exe', posix(script)],
                                stdout=output, stderr=subprocess.STDOUT)
    if result.returncode:
        raise RuntimeError(f'Software video build failed. See {log}')
    return write_report(host)

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--host', action='store_true')
    parser.add_argument('--report-only', action='store_true')
    args = parser.parse_args()
    if args.report_only: write_report(args.host)
    else: build(args.host)
