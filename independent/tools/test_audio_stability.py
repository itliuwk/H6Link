"""Run the production PCM clock/mixer with long jitter, gap and stall scenarios."""
# SPDX-License-Identifier: GPL-3.0-or-later
import importlib.util
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('h6build', ROOT / 'build.py')
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)

def run():
    env = dict(os.environ)
    env['PATH'] = str(base.DEFAULT_LLVM) + os.pathsep + env.get('PATH', '')
    with tempfile.TemporaryDirectory(prefix='h6-audio-stability-') as temp:
        exe = Path(temp) / 'audio.exe'
        subprocess.run([str(base.DEFAULT_LLVM / 'x86_64-w64-mingw32-clang.exe'), '-std=c11',
                        '-O2', '-Wall', '-Werror', '-Wno-unused-function', '-I', str(ROOT.parent),
                        str(ROOT / 'tools/audio_stability_test.c'), '-o', str(exe)], check=True)
        subprocess.run([str(exe)], env=env, check=True)
    report = {'version': base.VERSION, 'continuous_44100hz_simulated_seconds': 1800,
              'continuous_44100hz_adaptive_modes_tested': [False, True],
              'grouped_20_aac_packets_control_reproduces_trim_and_silence': 'passed',
              'grouped_20_aac_packets_adaptive_120_seconds': 'passed',
              'irregular_worker_large_uptime_120_seconds': 'passed',
              'short_gap_silence_and_pause_resume': 'passed', 'burst_and_backlog_limits': 'passed',
              'no_catchup_burst': 'passed', 'four_prebuffers_and_overlapping_prompt': 'passed',
              'delayed_write_completion_pacing': 'passed',
              'signal_silence_stride_extremes_invalid_and_production_mixer': 'passed',
              'device_tested': False,
              'source_sha256': {str(path.relative_to(ROOT.parent).as_posix()): hashlib.sha256(path.read_bytes()).hexdigest()
                                for path in (ROOT.parent / 'CarLifeOutput/Media.h', ROOT / 'ios/AudioSignal.h', ROOT / 'tools/audio_stability_test.c')}}
    (ROOT / 'dist').mkdir(exist_ok=True)
    (ROOT / f'dist/audio-validation-{base.VERSION}.json').write_text(json.dumps(report, indent=2)+'\n', encoding='utf-8')
    print(json.dumps(report))

if __name__ == '__main__':
    run()
