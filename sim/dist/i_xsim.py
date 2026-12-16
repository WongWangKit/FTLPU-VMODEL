"""v3.4 I-loader regressions, one machine-wide admission per case."""
from pathlib import Path
import argparse
import subprocess as sp
import sys

repo = Path(__file__).resolve().parents[2]
tools = repo.parents[1] / 'learn/vmodel_main_icu_merge_20261201/scripts'
cases = {
    'relay': ('sim/program_load/filelist_bparallel_relay.f', 'sim/program_load/bparallel_relay_tb.sv', '^PASS B_PARALLEL '),
    'load': ('sim/program_load/filelist_bparallel_load.f', 'sim/program_load/bparallel_load_tb.sv', '^PASS B_PARALLEL_LOAD '),
    'overlap': ('sim/dist/i_loader.f', 'sim/dist/i_loader_tb.sv', '^PASS I_LOADER '),
}
p = argparse.ArgumentParser()
p.add_argument('out', type=Path)
p.add_argument('case', choices=cases)
a = p.parse_args()
if not a.out.resolve().is_relative_to(Path('D:/LPU-scratch')) or a.out.exists():
    p.error('choose a fresh D:/LPU-scratch path')
manifest, fixture, marker = cases[a.case]
cmd = [sys.executable, '-B', tools / 'v1_admit.py', a.out.resolve(),
       sys.executable, '-B', tools / 'v1_xsim.py', repo, 'WORK', manifest, fixture,
       '--marker', marker]
sys.exit(sp.call(cmd, cwd=repo))
