"""Generate the original opaque H6 icon using the Python standard library."""
# SPDX-License-Identifier: GPL-3.0-or-later
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))


def generate():
    # Seven-row pixel lettering, drawn at 4x resolution and box-filtered.
    letters = ['10001 01110', '10001 10000', '10001 10000', '11111 11110',
               '10001 10001', '10001 10001', '10001 01110']
    for size, suffix in [(120, '@2x'), (180, '@3x')]:
        scale = 4
        image_size = size * scale
        cell = image_size / 15
        rows = []
        for y in range(size):
            row = bytearray([0])
            for x in range(size):
                totals = [0, 0, 0]
                for sy in range(scale):
                    for sx in range(scale):
                        px, py = x * scale + sx, y * scale + sy
                        gx = int((px - cell * 2) / cell) if px >= cell * 2 else -1
                        gy = int((py - cell * 4) / cell) if py >= cell * 4 else -1
                        letter = 0 <= gx < 11 and 0 <= gy < 7 and letters[gy][gx] == '1'
                        accent = cell*2 <= px < cell*13 and cell*12 <= py < cell*12.45
                        color = (230, 245, 255) if letter else ((58, 192, 255) if accent else (10, 28 + int(py / image_size * 15), 59 + int(px / image_size * 25)))
                        for i in range(3): totals[i] += color[i]
                row.extend(value // (scale * scale) for value in totals)
            rows.append(row)
        png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 2, 0, 0, 0))
        png += chunk(b'IDAT', zlib.compress(b''.join(rows), 9)) + chunk(b'IEND', b'')
        (ROOT / 'assets' / f'H6Icon60{suffix}.png').write_bytes(png)


if __name__ == '__main__':
    generate()
