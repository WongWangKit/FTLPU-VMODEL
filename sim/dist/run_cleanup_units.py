"""Use the shared Windows XSim scheduler, including for small combinational tests."""
import subprocess
import sys
from pathlib import Path

repo = Path(__file__).resolve().parents[2]
tools = repo.parents[1] / 'learn/vmodel_main_icu_merge_20261201/scripts'
out = Path(sys.argv[1]).resolve()
if not out.is_relative_to(Path("D:/LPU-scratch")) or out.exists():
    raise SystemExit("need a fresh directory under D:/LPU-scratch")
tests = [('fifo', 'sim/dist/fifo.f', 'sim/dist/fifo_contract_tb.sv', '^PASS FIFO ')]
for op in ('recip', 'rsqrt'):
    top = f'lpu_vxm_{op}_linear_fixed_tb'
    tests.append((op, 'sim/filelist_vxm_log.f', f'sim/tb/vxm/{top}.sv', f'^{top.upper()}_PASS'))
failed = []
for name, manifest, tb, marker in tests:
    cmd = [sys.executable, '-B', tools/'v1_admit.py', out/name,
           sys.executable, '-B', tools/'v1_xsim.py', repo, 'WORK',
           manifest, tb, '--marker', marker]
    if subprocess.call(cmd, cwd=repo):
        failed.append(name)
if failed:
    sys.exit(', '.join(failed))
