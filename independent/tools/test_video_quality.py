"""Compare the runtime codec with an archived release using silent synthetic UI."""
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
import time
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('h6video_test', ROOT / 'tools/test_software_video.py')
codec_test = importlib.util.module_from_spec(spec)
spec.loader.exec_module(codec_test)
W, H, FRAMES = 1280, 720, 60
DIGITS = ('111101101101111', '010110010010111', '111001111100111',
          '111001111001111', '101101111001001', '111100111001111',
          '111100111101111', '111001001001001', '111101111101111',
          '111101111001111')


def ui_frame(scene):
    image = bytearray([28 if scene != 1 else 214]) * (W * H)

    def rect(x, y, width, height, value):
        for row in range(max(0, y), min(H, y + height)):
            left, right = max(0, x), min(W, x + width)
            if right > left:
                image[row * W + left:row * W + right] = bytes([value]) * (right - left)

    def number(text, x, y, size, value):
        for digit in str(text):
            for row in range(5):
                for column in range(3):
                    if DIGITS[int(digit)][row * 3 + column] == '1':
                        rect(x + column * size, y + row * size, size, size, value)
            x += 4 * size

    if scene == 2:
        for y in range(H):
            center = 240 + (y * 17 // 23)
            rect(center, y, 15, 1, 110)
            rect(center + 5, y, 5, 1, 210)
            for x in range(0, W, 89):
                rect((x + y // 3) % W, y, 2, 1, 73)
        for y in range(36, H, 61):
            rect(0, y, W, 2, 86)
    contrast = 226 if scene != 1 else 30
    spacing = (27, 23, 49, 33)[scene]
    for row, y in enumerate(range(12, H - 18, spacing)):
        for column, x in enumerate(range(16, W - 72, 88)):
            number((row * 137 + column * 53) % 10000, x, y, 2, contrast)
    for i in range(8):
        rect(i * 160, H - 28, 156, 20, 16 + 30 * i)
    # Chroma patches and thin luma lines also exercise edge and color retention.
    chroma = []
    for values in ((90, 160, 128, 200, 70, 128, 110, 145),
                   (180, 90, 128, 70, 190, 128, 155, 100)):
        plane = bytearray([128]) * (W * H // 4)
        for row in range(H // 2 - 14, H // 2 - 4):
            for i, value in enumerate(values):
                plane[row * (W // 2) + i * 80:row * (W // 2) + i * 80 + 78] = bytes([value]) * 78
        chroma.append(plane)
    return bytes(image + chroma[0] + chroma[1])


def compile_codec(source, destination, env, runner):
    tools = codec_test.base.DEFAULT_LLVM
    software = Path(os.environ['TEMP']) / 'H6Link-software-video/host/install'
    subprocess.run([str(tools / 'x86_64-w64-mingw32-clang.exe'), '-O2', '-Wall', '-Werror',
                    '-I', str(software / 'include'), str(source),
                    str(runner), '-L', str(software / 'lib'),
                    '-lavcodec', '-lavutil', '-lx264', '-lwinpthread', '-lbcrypt', '-lole32', '-luuid',
                    '-o', str(destination)], check=True, env=env)


def compare(ffmpeg, reference, actual):
    result = subprocess.run([str(ffmpeg), '-hide_banner', '-i', str(reference), '-i', str(actual),
                             '-filter_complex', '[0:v]settb=1/20,setpts=N,split[r0][r1];[1:v]settb=1/20,setpts=N,split[o0][o1];[o0][r0]psnr[p];[o1][r1]ssim[s]',
                             '-map', '[p]', '-map', '[s]', '-f', 'null', '-'],
                            capture_output=True, text=True, check=True)
    psnr = re.search(r'PSNR y:([0-9.inf]+)', result.stderr)
    ssim = re.search(r'All:([0-9.]+)', result.stderr)
    assert psnr and ssim, result.stderr
    return float(psnr[1]), float(ssim[1])


def test(ffmpeg, baseline_archive):
    env = dict(os.environ)
    env['PATH'] = str(codec_test.base.DEFAULT_LLVM) + os.pathsep + env.get('PATH', '')
    cases = []
    with tempfile.TemporaryDirectory(prefix='h6-quality-') as temporary:
        work = Path(temporary)
        with zipfile.ZipFile(baseline_archive) as archive:
            baseline = archive.read('H6Link/independent/ios/SoftwareVideo.c')
            (work / 'SoftwareVideo.c').write_bytes(baseline)
            (work / 'SoftwareVideo.h').write_bytes(archive.read('H6Link/independent/ios/SoftwareVideo.h'))
            # Keep the comparison harness fixed to the baseline API.
            runner=work/'software_video_test.c'
            runner.write_text(archive.read('H6Link/independent/tools/software_video_test.c').decode('utf-8').replace(
                '"../ios/SoftwareVideo.h"','"SoftwareVideo.h"').replace(
                'assert(argc == 3);','assert(argc == 3 || argc == 4);').replace(
                'assert(feof(input) && streams == 4 && total == 240);','assert(feof(input) && streams && total);'),encoding='utf-8')
        assert b'f_rf_constant = 24' in baseline and b'i_vbv_max_bitrate = 8000' in baseline
        executables = {}
        for name, source in [('previous', work / 'SoftwareVideo.c'), ('current', ROOT / 'ios/SoftwareVideo.c')]:
            executables[name] = work / (name + '.exe')
            compile_codec(source, executables[name], env, runner)
        for scene, title in enumerate(('dense_dark_labels', 'dense_light_labels', 'map_roads', 'color_patches')):
            raw, source, packets = work / 'scene.yuv', work / 'source.h264', work / 'scene.packets'
            raw.write_bytes(ui_frame(scene))
            subprocess.run([str(ffmpeg), '-hide_banner', '-loglevel', 'error', '-y', '-stream_loop', '-1',
                            '-f', 'rawvideo', '-pixel_format', 'yuv420p', '-video_size', f'{W}x{H}',
                            '-framerate', '20', '-i', str(raw), '-frames:v', str(FRAMES),
                            '-c:v', 'libx264', '-crf', '10', '-profile:v', 'high',
                            '-color_range', 'tv', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709',
                            '-x264-params', 'aud=1:bframes=0:keyint=20:scenecut=0:colorprim=bt709:transfer=bt709:colormatrix=bt709:fullrange=off', '-f', 'h264', str(source)], check=True)
            units, unit = [], bytearray()
            for nal in codec_test.nals(source.read_bytes()):
                if nal[0] & 31 == 9 and unit:
                    units.append(bytes(unit)); unit.clear()
                unit += bytes([0, 0, 0, 1]) + nal
            if unit: units.append(bytes(unit))
            assert len(units) == FRAMES
            packets.write_bytes(struct.pack('<IIIII', FRAMES, W, H, 0, 1) +
                                b''.join(struct.pack('<I', len(unit)) + unit for unit in units))
            case = {'scene': title, 'frames': FRAMES}
            for name, executable in executables.items():
                output = work / (name + '.h264')
                began = time.monotonic()
                subprocess.run([str(executable), str(packets), str(output), '--quality'],
                               env=env, check=True, capture_output=True)
                elapsed = time.monotonic() - began
                psnr, ssim = compare(ffmpeg, source, output)
                nals = codec_test.nals(output.read_bytes())
                assert sum(n[0] & 31 == 7 for n in nals) == FRAMES
                assert all(n[1] == 66 and n[3] == 31 for n in nals if n[0] & 31 == 7)
                assert not any(n[0] & 31 == 1 for n in nals)
                case[name] = {'luma_psnr_db': round(psnr, 3), 'ssim': ssim,
                              'output_mbps_at_20fps': round(output.stat().st_size * 8 * 20 / FRAMES / 1000000, 3),
                              'host_seconds': round(elapsed, 3)}
                if name == 'current':
                    metadata = subprocess.run([str(ffmpeg), '-hide_banner', '-i', str(output),
                                               '-frames:v', '1', '-vf', 'showinfo', '-f', 'null', '-'],
                                              check=True, capture_output=True, text=True).stderr
                    assert 'color_space:bt709' in metadata and 'color_range:tv' in metadata
                    assert 'color_primaries:bt709' in metadata and 'color_trc:bt709' in metadata
            assert case['current']['luma_psnr_db'] > case['previous']['luma_psnr_db'], case
            assert case['current']['ssim'] > case['previous']['ssim'], case
            cases.append(case)
        report = {'version': codec_test.base.VERSION, 'baseline_archive_sha256': hashlib.sha256(baseline_archive.read_bytes()).hexdigest(),
                  'baseline_codec_sha256': hashlib.sha256(baseline).hexdigest(),
                  'current_codec_sha256': hashlib.sha256((ROOT / 'ios/SoftwareVideo.c').read_bytes()).hexdigest(),
                  'synthetic_ui_comparison': 'passed', 'color_metadata_bt709': 'passed', 'cases': cases,
                  'device_display_tested': False, 'host_timing_is_not_phone_performance': True}
        destination = ROOT / f'dist/video-quality-validation-{codec_test.base.VERSION}.json'
        destination.write_text(json.dumps(report, indent=2) + chr(10), encoding='utf-8')
        print(json.dumps(report))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ffmpeg', type=Path, required=True)
    parser.add_argument('--baseline-archive', type=Path, required=True)
    args = parser.parse_args()
    test(args.ffmpeg, args.baseline_archive)
