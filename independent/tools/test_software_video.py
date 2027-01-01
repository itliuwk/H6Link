"""Execute the runtime C codec against silent synthetic High-profile H.264."""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import importlib.util
import json
import os
import re
import struct
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('h6build', ROOT / 'build.py')
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)


def nals(data):
    return [part for part in re.split(b'\x00\x00\x00?\x01', data) if part]


def test(ffmpeg):
    software = Path(os.environ['TEMP']) / 'H6Link-software-video/host/install'
    tools = base.DEFAULT_LLVM
    env = dict(os.environ)
    env['PATH'] = str(tools) + os.pathsep + env.get('PATH', '')
    with tempfile.TemporaryDirectory(prefix='h6-software-test-') as temp:
        work = Path(temp)
        executable = work / 'codec-test.exe'
        subprocess.run([str(tools / 'x86_64-w64-mingw32-clang.exe'), '-O2', '-Wall', '-Werror',
                        '-I', str(software / 'include'), str(ROOT / 'ios/SoftwareVideo.c'),
                        str(ROOT / 'tools/software_video_test.c'), '-L', str(software / 'lib'),
                        '-lavcodec', '-lavutil', '-lx264', '-lwinpthread', '-lbcrypt', '-lole32', '-luuid',
                        '-o', str(executable)], check=True)
        scaler = work / 'scale-test.exe'
        subprocess.run([str(tools / 'x86_64-w64-mingw32-clang.exe'), '-O2', '-Wall', '-Werror',
                        '-I', str(software / 'include'), str(ROOT / 'tools/software_scale_test.c'),
                        '-L', str(software / 'lib'), '-lavcodec', '-lavutil', '-lx264',
                        '-lwinpthread', '-lbcrypt', '-lole32', '-luuid', '-o', str(scaler)], check=True)
        subprocess.run([str(scaler)], env=env, check=True)
        framed = bytearray()
        cases = ((1280, 720, False, True), (1280, 720, True, False),
                 (960, 540, True, True), (960, 540, False, False))
        for index, (width, height, full_range, reset) in enumerate(cases):
            color = 'smpte170m' if index == 1 else 'bt709'
            source = work / f'{width}-{int(full_range)}.h264'
            subprocess.run([str(ffmpeg), '-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
                            '-i', f'testsrc2=size={width}x{height}:rate=30', '-frames:v', '60',
                            '-vf', 'scale=in_range=tv:out_range=' + ('pc' if full_range else 'tv'),
                            '-c:v', 'libx264', '-profile:v', 'high', '-pix_fmt', 'yuvj420p' if full_range else 'yuv420p',
                            '-color_range', 'pc' if full_range else 'tv',
                            '-colorspace', color, '-color_primaries', color, '-color_trc', color,
                            '-x264-params', f'aud=1:bframes=0:keyint=30:scenecut=0:colorprim={color}:transfer={color}:colormatrix={color}:fullrange=' + ('on' if full_range else 'off'),
                            '-f', 'h264', str(source)], check=True)
            units, current = [], bytearray()
            types = []
            for nal in nals(source.read_bytes()):
                kind = nal[0] & 31
                if kind == 9 and current:
                    units.append(bytes(current)); current.clear()
                current += b'\x00\x00\x00\x01' + nal
                types.append(kind)
            if current: units.append(bytes(current))
            assert len(units) == 60 and 1 in types and 5 in types
            assert next(n for n in nals(source.read_bytes()) if n[0] & 31 == 7)[1] == 100
            framed += struct.pack('<IIIII', len(units), width, height, int(full_range), int(reset))
            for unit in units: framed += struct.pack('<I', len(unit)) + unit
        packets, output = work / 'input.packets', work / 'output.h264'
        packets.write_bytes(framed)
        began = time.monotonic()
        subprocess.run([str(executable), str(packets), str(output)], env=env, check=True)
        elapsed = time.monotonic() - began
        output_nals = nals(output.read_bytes())
        sps = [n for n in output_nals if n[0] & 31 == 7]
        assert len(sps) == 240 and all(n[1] == 66 and n[3] == 31 for n in sps)
        assert not any(n[0] & 31 == 1 for n in output_nals)
        assert sum(n[0] & 31 == 5 for n in output_nals) >= 240
        pictures, picture = [], bytearray()
        for nal in output_nals:
            if nal[0] & 31 == 7 and picture:
                pictures.append(bytes(picture)); picture.clear()
            picture += bytes([0, 0, 0, 1]) + nal
        if picture: pictures.append(bytes(picture))
        assert len(pictures) == 240
        output_cases = []
        for index in range(4):
            path = work / f'output-case-{index}.h264'
            path.write_bytes(b''.join(pictures[index * 60:(index + 1) * 60]))
            output_cases.append(path)
        subprocess.run([str(ffmpeg), '-hide_banner', '-loglevel', 'error', '-xerror',
                        '-f', 'h264', '-i', str(output), '-f', 'null', '-'], check=True)
        for index in range(4):
            color = 'smpte170m' if index == 1 else 'bt709'
            metadata = subprocess.run([str(ffmpeg), '-hide_banner', '-i', str(output_cases[index]),
                                       '-vf', 'showinfo', '-frames:v', '1',
                                       '-f', 'null', '-'], check=True, capture_output=True, text=True).stderr
            assert f'color_space:{color}' in metadata and 'color_range:tv' in metadata, metadata
            assert f'color_primaries:{color}' in metadata and f'color_trc:{color}' in metadata
        def first_luma(path, frame=0, full_range=False):
            raw = subprocess.check_output([str(ffmpeg), '-hide_banner', '-loglevel', 'error',
                                            '-f', 'h264', '-i', str(path),
                                            '-vf', f'select=eq(n\\,{frame}),scale=1280:720:flags=bilinear:in_range=' + ('pc' if full_range else 'tv') + ':out_range=tv',
                                            '-frames:v', '1', '-pix_fmt', 'yuv420p', '-f', 'rawvideo', '-'])
            return raw[:1280 * 720]
        errors = []
        for index, (width, height, full_range, reset) in enumerate(cases):
            reference = first_luma(work / f'{width}-{int(full_range)}.h264', full_range=full_range)
            actual = first_luma(output_cases[index])
            assert len(reference) == len(actual) == 1280 * 720
            error = sum(abs(a - b) for a, b in zip(reference, actual)) / len(reference)
            assert error < 3, (width, full_range, error)
            errors.append(round(error, 3))
        report = {'version': base.VERSION, 'pictures': 240, 'input_profile': 'High with predictive frames, limited and full range',
                  'output_profile': 'Baseline level 3.1, all IDR, 1280x720',
                  'runtime_c_codec': 'passed', 'reset_and_resize': 'passed',
                  'decode_only_preview_matches_preencode_canvas_240_frames': 'passed',
                  'malformed_input': 'passed', 'independent_ffmpeg_decode': 'passed',
                  'range_transitions_without_reset': 'passed',
                  'bilinear_scaler_edges_stride_range': 'passed',
                  'color_metadata_changes_without_decoder_reset': 'passed',
                  'limited_full_range_luma_mean_absolute_errors': errors,
                  'host_elapsed_seconds': round(elapsed, 3), 'ios_device_tested': False}
        destination = ROOT / f'dist/software-video-validation-{base.VERSION}.json'
        destination.parent.mkdir(exist_ok=True)
        destination.write_text(json.dumps(report, indent=2) + '\n')
        print(json.dumps(report))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ffmpeg', required=True, type=Path)
    test(parser.parse_args().ffmpeg)
