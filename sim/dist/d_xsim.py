"""Distributed data-plane test. One admission / closure / snapshot per geometry."""
from pathlib import Path
import argparse
import subprocess as sp
import sys

repo = Path(__file__).resolve().parents[2]
tools = repo.parents[1] / "learn/vmodel_main_icu_merge_20261201/scripts"
p = argparse.ArgumentParser()
p.add_argument("out", type=Path)
p.add_argument("--tiles", type=int, choices=[2, 4], default=4)
p.add_argument("--reads", type=int, choices=[24, 32, 48], default=24)
p.add_argument("--writes", type=int, choices=[8, 16, 32], default=16)
a = p.parse_args()
if not a.out.resolve().is_relative_to(Path("D:/LPU-scratch")) or a.out.exists():
    p.error("choose a fresh D:/LPU-scratch path")
cmd = [sys.executable, "-B", tools / "v1_admit.py", a.out.resolve(),
       sys.executable, "-B", tools / "v1_xsim.py", repo, "WORK",
       "sim/dist/dfilelist.f", "sim/dist/ddata_tb.sv", "--marker", "^PASS D_DATA ",
       "--param", f"T={a.tiles}", "--param", f"O_R={a.reads}", "--param", f"O_W={a.writes}"]
sys.exit(sp.call(cmd, cwd=repo))
