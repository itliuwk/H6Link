"""Generate original, silent diagnostic video for the standalone H6Link app."""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import hashlib
import json
import re
import struct
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def access_units(data):
    starts = list(re.finditer(b'\x00\x00\x00\x01|\x00\x00\x01', data))
    aud = [match.start() for match in starts if data[match.end()] & 31 == 9]
    if not aud or aud[0] != 0:
        raise ValueError('Encoder must emit an AUD before every access unit')
    return [data[a:b] for a, b in zip(aud, aud[1:] + [len(data)])]


def generate(ffmpeg, output):
    output.mkdir(parents=True, exist_ok=True)
    metadata = {}
    with tempfile.TemporaryDirectory() as temporary:
        for name, background, accent in [('blue', '0x092347', '0x43c8ff'), ('orange', '0x4a210a', '0xffad45')]:
            raw = Path(temporary) / (name + '.h264')
            filters = (
                'drawgrid=w=160:h=90:t=1:c=white@0.12,'
                'drawbox=x=80:y=80:w=1120:h=560:c=white@0.6:t=4,'
                f'drawbox=x=140:y=160:w=1000:h=80:c={accent}:t=fill,'
                'drawbox=x=140:y=460:w=1000:h=80:c=white@0.45:t=fill,'
                f'drawbox=x=590:y=290:w=100:h=100:c={accent}:t=fill'
            )
            subprocess.run([str(ffmpeg), '-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
                            '-i', f'color=c={background}:s=1280x720:r=10:d=1', '-vf', filters,
                            '-an', '-c:v', 'libx264', '-profile:v', 'baseline', '-level:v', '3.1',
                            '-pix_fmt', 'yuv420p', '-preset', 'veryfast', '-tune', 'zerolatency',
                            '-x264-params', 'keyint=1:aud=1:repeat-headers=1', '-f', 'h264', str(raw)], check=True)
            units = access_units(raw.read_bytes())
            assert len(units) == 10
            packed = b'H6V1' + struct.pack('>IIII', 1280, 720, 10, len(units))
            packed += b''.join(struct.pack('>I', len(unit)) + unit for unit in units)
            target = output / f'test-{name}.h6v'
            target.write_bytes(packed)
            metadata[target.name] = {'sha256': hashlib.sha256(packed).hexdigest(), 'frames': len(units), 'bytes': len(packed)}
    (output / 'manifest.json').write_text(json.dumps(metadata, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('ffmpeg', type=Path)
    parser.add_argument('--output', type=Path, default=ROOT / 'assets')
    args = parser.parse_args()
    generate(args.ffmpeg, args.output)
