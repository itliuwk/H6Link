"""Run the production profile store with a fake Keychain on macOS.
Windows only cross-compiles the same regression harness; it cannot execute Apple frameworks.
"""
import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('h6build',ROOT/'build.py')
base=importlib.util.module_from_spec(spec); spec.loader.exec_module(base)

def test():
    runtime=False
    if sys.platform=='darwin':
        with tempfile.TemporaryDirectory(prefix='h6-wifi-') as directory:
            exe=Path(directory)/'profiles'
            subprocess.run(['xcrun','clang','-fobjc-arc','-Wall','-Wextra','-Werror',
                            '-framework','Foundation','-framework','Security',
                            str(ROOT/'tools/wifi_profiles_test.m'),'-o',str(exe)],check=True)
            subprocess.run([str(exe)],check=True)
        runtime=True
    elif sys.platform=='win32':
        temp=Path(os.environ['TEMP'])/'H6Link-swift-build'
        subprocess.run([str(base.DEFAULT_LLVM/'clang-23.exe'),'-target','arm64-apple-ios16.4',
                        '-isysroot',str(temp/'iPhoneOS16.5.sdk'),'-resource-dir',
                        str(temp/'toolchain/Toolchains/5.10.1+Asserts/usr/lib/swift/clang'),
                        '-fblocks','-fobjc-arc','-Wall','-Wextra','-Werror','-fsyntax-only',
                        str(ROOT/'tools/wifi_profiles_test.m')],check=True)
    else:
        raise RuntimeError('This test requires macOS Foundation or the Windows iOS cross-toolchain.')
    paths=['ios/WiFiCredentials.h','ios/WiFiCredentials.m','ios/Main.m','tools/wifi_profiles_test.m']
    result={'version':base.VERSION,'profile_regression_harness_compiled':True,
            'profile_regression_harness_executed':runtime,'real_keychain_tested':False,
            'ui_device_tested':False,'test_storage':'in-memory Keychain; isolated defaults suite',
            'source_sha256':{name:hashlib.sha256((ROOT/name).read_bytes()).hexdigest() for name in paths}}
    (ROOT/'dist').mkdir(exist_ok=True)
    (ROOT/f'dist/wifi-profiles-validation-{base.VERSION}.json').write_text(
        json.dumps(result,ensure_ascii=False,indent=2)+chr(10),encoding='utf-8')
    print(json.dumps(result,ensure_ascii=False))

if __name__=='__main__': test()
