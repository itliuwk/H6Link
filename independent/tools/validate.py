"""Run the portable C tests and replay the actual bundled video access units."""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import importlib.util
import json
import os
import struct
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('h6build', ROOT / 'build.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


def run(tools, ffmpeg=None):
    build.validate_assets()
    with tempfile.TemporaryDirectory() as temporary:
        work = Path(temporary)
        executable = work / 'core-test.exe'
        subprocess.run([str(tools / 'x86_64-w64-mingw32-clang.exe'), '-std=c11', '-Wall', '-Werror',
                        '-O2', '-I', str(ROOT.parent), str(ROOT / 'tools/test_core.c'), '-o', str(executable)], check=True)
        environment = dict(os.environ)
        environment['PATH'] = str(tools) + os.pathsep + environment.get('PATH', '')
        subprocess.run([str(executable)], env=environment, check=True)
        unit_count = 0
        for name in ['test-blue', 'test-orange']:
            data = (ROOT / 'assets' / (name + '.h6v')).read_bytes()
            count, = struct.unpack_from('>I', data, 16)
            cursor = 20
            units = []
            for _ in range(count):
                length, = struct.unpack_from('>I', data, cursor)
                cursor += 4
                units.append(data[cursor:cursor + length])
                cursor += length
            # Three loops test switching back to the first independently decodable AU.
            packet_file = work / (name + '.packets')
            replay = units * 3
            packet_file.write_bytes(b''.join(struct.pack('>III', len(unit), index * 100, 0x20001) + unit
                                            for index, unit in enumerate(replay)))
            subprocess.run([str(executable), str(packet_file)], env=environment, check=True)
            unit_count += len(replay)
            if ffmpeg:
                stream_file = work / (name + '.h264')
                stream_file.write_bytes(b''.join(replay))
                subprocess.run([str(ffmpeg), '-hide_banner', '-loglevel', 'error', '-xerror',
                                '-f', 'h264', '-i', str(stream_file), '-f', 'null', '-'], check=True)
        return {'version': build.VERSION, 'c_core_tests': 'passed',
                'media_keys_tcp_splits_mapping_and_hid_layout': 'passed',
                'ios_input_stream_regression': 'passed', 'video_replay_access_units': unit_count,
                'command_handshake_0708_all_splits': 'passed',
                'opaque_metadata_combinations': 65536, 'version_field_validation': 'passed',
                'head_unit_protobuf_public_fields_and_tcp_splits': 'passed',
                'head_unit_sensitive_field_exclusion': 'passed',
                'head_unit_fuzz_cases': 10000,
                'audio_prebuffer_60_80_120_160ms': 'passed',
                'ffmpeg_decode': 'passed' if ffmpeg else 'not_run', 'device_tested': False}


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--llvm-bin', type=Path, default=build.DEFAULT_LLVM)
    parser.add_argument('--ffmpeg', type=Path)
    args = parser.parse_args()
    result = run(args.llvm_bin.resolve(), args.ffmpeg.resolve() if args.ffmpeg else None)
    destination = ROOT / f'dist/validation-{build.VERSION}.json'
    destination.parent.mkdir(exist_ok=True)
    destination.write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(result))
