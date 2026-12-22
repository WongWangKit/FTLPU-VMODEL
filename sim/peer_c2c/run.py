"""Run distributed DMA (dma), a looped product (t4), or a real pair (t5).
Historical names select topology, not the removed single-AXI image ABI.
"""
import argparse
import subprocess
import sys
from pathlib import Path

ap = argparse.ArgumentParser(description=__doc__)
ap.add_argument('--suite', choices=('dma','t4','t5'), required=True)
ap.add_argument('--bytes', type=int, choices=(16,32), required=True)
ap.add_argument('--out', type=Path, required=True)
opt = ap.parse_args()
tools = Path(__file__).resolve().parents[1] / 'dist'
tiles = str(opt.bytes // 8)
if opt.suite == 'dma':
    args = [tools/'d_xsim.py', opt.out, '--tiles', tiles]
    if opt.bytes == 16:
        args += ['--reads', '48', '--writes', '32']
else:
    args = [tools/'run.py', opt.out, 'system', '--tiles', tiles]
    if opt.suite == 't5':
        args.append('--pair')
print('Distributed AXI product test; not legacy image replay:', *args, flush=True)
sys.exit(subprocess.call([sys.executable, '-B', *args]))
