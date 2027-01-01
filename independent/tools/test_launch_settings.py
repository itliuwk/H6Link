"""Execute the launch guard and inspect Keychain/UI wiring. No iOS runtime test."""
# SPDX-License-Identifier: GPL-3.0-or-later
import hashlib
import importlib.util
import json
import subprocess
import tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('h6build',ROOT/'build.py')
base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)

def test():
    with tempfile.TemporaryDirectory(prefix='h6-launch-') as temporary:
        exe=Path(temporary)/'launch.exe'
        subprocess.run([str(base.DEFAULT_LLVM/'x86_64-w64-mingw32-clang.exe'),
                        '-O2','-Wall','-Wextra','-Werror',str(ROOT/'tools/launch_policy_test.c'),
                        '-o',str(exe)],check=True)
        subprocess.run([str(exe)],check=True)
    main=(ROOT/'ios/Main.m').read_text(encoding='utf-8')
    settings=(ROOT/'ios/Settings.m').read_text(encoding='utf-8')
    credentials=(ROOT/'ios/WiFiCredentials.m').read_text(encoding='utf-8')
    def method(name):
        return main.split('- (void)'+name+' {',1)[1].split('\n- (',1)[0]
    launch=method('attemptLaunchConnection')
    assert launch.index('loadViewIfNeeded')<launch.index('h6ConsumeLaunchAttempt')
    assert launch.index('h6ConsumeLaunchAttempt')<launch.index('credentialsReadable')<launch.index('startConnectionAutomatically:YES')
    assert '!savedSSID.length' in launch
    assert main.count('[self startConnectionAutomatically:YES]')==1
    assert main.count('[self.controller attemptLaunchConnection]')==1
    assert 'sceneDidBecomeActive:' in main
    for name in ('enterForeground','enterBackground','updatePreview','autoConnectChanged','startRefresh'):
        assert 'attemptLaunchConnection' not in method(name),name
        assert 'startConnectionAutomatically:YES' not in method(name),name
    for name in ('toggle','stop'):
        assert 'h6CancelLaunchAttempt(&launchPolicy)' in method(name),name
    assert '@"H6AutoConnect":@0' in settings
    assert '@"H6AutoConnect":@[@0,@1]' in settings
    assert '[H6Settings setInteger:autoConnectSwitch.on ? 1 : 0 key:@"H6AutoConnect"]' in main
    assert 'addObject:autoConnectSwitch' not in main
    assert 'password' not in settings
    for marker in ('SecItemCopyMatching','SecItemUpdate','SecItemAdd',
                   'kSecAttrAccessibleWhenUnlockedThisDeviceOnly','kSecAttrSynchronizable:@NO',
                   'NSPropertyListBinaryFormat_v1_0','data.length>H6WiFiStoreByteLimit'):
        assert marker in credentials,marker
    assert 'SecItemDelete' not in credentials
    assert 'setObject:password' not in credentials and 'setObject:secret' not in credentials
    write=credentials.split('+ (BOOL)writeStore:',1)[1].split('\n+ (',1)[0]
    assert write.index('if(status!=errSecSuccess) { [self report:status error:error]; return NO; }')<write.index('NSUserDefaults')
    persist=main.split('- (BOOL)persistWiFiAddingToList:(BOOL)addToList {',1)[1].split('\n- (',1)[0]
    assert persist.index('if(!wifiDirty && !addToList) return credentialsReadable')<persist.index('saveSSID:')
    assert persist.index('saveSSID:')<persist.index('credentialsReadable=YES')
    for name in ('wifiEditingEnded','saveWiFi','autoConnectChanged','enterBackground','stop'):
        assert 'persistWiFi' in method(name),name
    assert 'scheduledTimerWithTimeInterval:.4' in method('wifiEdited')
    assert '[self dismissKeyboard]; [self persistWiFi]' in method('startConnectionAutomatically:(BOOL)automatic')
    paths=['ios/Main.m','ios/Settings.m','ios/WiFiCredentials.h','ios/WiFiCredentials.m','ios/LaunchPolicy.h']
    result={'version':base.VERSION,'launch_guard_executable':'passed',
            'launch_state_combinations':8,'repeat_activations':8000,
            'manual_cancel_and_fresh_process':'passed','ui_lifecycle_source_checks':'passed',
            'keychain_persistence_and_failure_source_checks':'passed',
            'keychain_runtime_tested':False,'ui_device_tested':False,'vehicle_tested':False,
            'source_sha256':{p:hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in paths}}
    path=ROOT/f'dist/launch-settings-validation-{base.VERSION}.json'
    path.parent.mkdir(exist_ok=True)
    path.write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    print(json.dumps(result,ensure_ascii=False))
if __name__=='__main__':test()
