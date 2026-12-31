"""Record CarPlay module evidence without extracting binaries or identity files."""
# SPDX-License-Identifier: GPL-3.0-or-later
import argparse
import hashlib
import json
import plistlib
import re
import struct
import zipfile
from pathlib import Path


MODULES = (
    'DirectAccessoryTransport', 'SameDeviceProbe', 'NativeReceiver',
    'CarPlayMediaSession', 'ScreenStream', 'CarPlayAudio', 'AudioStream',
)


def inspect(path):
    with zipfile.ZipFile(path) as archive:
        names = archive.namelist()
        plist_name, = [name for name in names
                       if name.startswith('Payload/') and name.count('/') == 2
                       and name.endswith('/Info.plist')]
        prefix = plist_name.removesuffix('Info.plist')
        info = plistlib.loads(archive.read(plist_name))
        executable = archive.read(prefix + info['CFBundleExecutable'])
        magic, cpu, _, filetype, count, command_size, _, _ = struct.unpack_from('<8I', executable)
        if (magic, cpu, filetype) != (0xfeedfacf, 0x100000c, 2):
            raise ValueError('Expected an ARM64 Mach-O executable')
        position = 32
        dependencies, encryption = [], []
        for _ in range(count):
            command, length = struct.unpack_from('<2I', executable, position)
            if length < 8 or position + length > 32 + command_size:
                raise ValueError('Invalid load command bounds')
            if command in (0x21, 0x2c):
                _, _, offset, size, cryptid = struct.unpack_from('<5I', executable, position)
                encryption.append(dict(offset=offset, size=size, cryptid=cryptid))
            if command in (0xc, 0x80000018, 0x8000001f):
                offset, = struct.unpack_from('<I', executable, position + 8)
                dependencies.append(executable[position + offset:position + length]
                                    .split(bytes([0]))[0].decode())
            position += length
        if position != 32 + command_size:
            raise ValueError('Load command size mismatch')
        encrypted = any(item['cryptid'] != 0 for item in encryption)
        strings = [] if encrypted else re.findall(rb'[ -~]{6,}', executable)
        modules = {}
        for name in MODULES:
            encoded = name.encode()
            modules[name] = dict(
                matching_string_count=sum(encoded in value for value in strings),
                source_filename_present=encoded + b'.swift' in strings
                    or encoded + b'.m' in strings,
            )
        notices = {}
        for name in ('THIRD_PARTY_NOTICES.txt', 'CarWithin-NOTICES.txt'):
            if prefix + name in names:
                data = archive.read(prefix + name).decode('utf-8')
                notices[name] = dict(
                    source_urls=sorted(set(re.findall(r'https://[a-zA-Z0-9./_#?=+-]+', data))),
                    gpl_mentioned='GPL-3.0' in data,
                    agpl_mentioned='AGPL-3.0' in data,
                    credential_redistribution_separate='credential redistribution rights' in data,
                )
        return dict(
            ipa_name=path.name, ipa_sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
            bundle_id=info['CFBundleIdentifier'], version=info['CFBundleShortVersionString'],
            build=info['CFBundleVersion'], encrypted=encrypted, encryption_commands=encryption,
            symbol_inspection_skipped=encrypted, modules=modules,
            frameworks=[name for name in names if '/Frameworks/' in name],
            bundled_source_files=[name for name in names if name.endswith(('.swift', '.m', '.h'))],
            identity_filenames=[name.removeprefix(prefix) for name in names if name.startswith(prefix + 'Identity/')],
            identity_contents_read=False, binaries_extracted=False,
            system_dependencies=dependencies, third_party_notices=notices,
            limitations=['String and symbol presence does not establish exact source correspondence or runtime success.'],
        )


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    result = inspect(args.ipa.resolve())
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + chr(10), encoding='utf-8')
    print(args.output.resolve())
    print(json.dumps({key: result[key] for key in ('version', 'build', 'encrypted', 'modules')}, indent=2))
