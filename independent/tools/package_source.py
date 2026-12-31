"""Package the standalone sources, shared headers, assets, and Rust workspace."""
# SPDX-License-Identifier: GPL-3.0-or-later
import zipfile
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKSPACE = ROOT.parent
spec = importlib.util.spec_from_file_location('h6build', ROOT / 'build.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


def package():
    destination = ROOT / f'dist/H6Link-{build.VERSION}-independent-source.zip'
    destination.parent.mkdir(parents=True, exist_ok=True)
    files = [path for path in ROOT.rglob('*') if path.is_file()
             and not any(part in {'dist', '__pycache__', '.local', 'Identity', '.build'} for part in path.relative_to(ROOT).parts)
             and path.suffix.lower() not in {'.ipa', '.p12', '.p7b', '.cer', '.x963', '.mobileprovision', '.o'}]
    files += list((WORKSPACE / 'CarLifeOutput').glob('*.h'))
    files += [WORKSPACE / name for name in ['Cargo.toml', 'Cargo.lock', '.gitignore']]
    with zipfile.ZipFile(destination, 'w', zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(files):
            archive.write(path, 'H6Link/' + path.relative_to(WORKSPACE).as_posix())
        report = ROOT / f'dist/H6Link-{build.VERSION}-carplay-unsigned.build.json'
        if report.is_file():
            archive.write(report, 'H6Link/independent/build-reports/' + report.name)
    with zipfile.ZipFile(destination) as archive:
        assert archive.testzip() is None
    print(destination)
    return destination


if __name__ == '__main__':
    package()
