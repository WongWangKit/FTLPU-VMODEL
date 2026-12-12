"""Windows functional regression. Run every case via the LPU-wide job gate."""
import argparse
import datetime
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

from run_vcs import ROOT, WEIGHT_CASES, target

p = argparse.ArgumentParser(description=__doc__)
p.add_argument("--m", type=int, choices=(4, 6, 8), default=4)
p.add_argument("--t", type=int, choices=(2, 4), default=2)
p.add_argument("--arm", type=int, choices=(0, 1), default=0)
p.add_argument("--cases", default=",".join(WEIGHT_CASES))
p.add_argument("--scratch", type=Path, default=Path("D:/LPU-scratch"))
a = p.parse_args()
cases = a.cases.split(",")
supported = set(WEIGHT_CASES) | {"W1","W3","W3_PREFILL","I_RECOVERY","QCTL", "W4", "W4_PAR", "W4_INDEX", "D_ORDER", "DATA_ERR", "FU_LUT_COLLISION","FU_DIAG","FU_LOCAL", "BALANCE", "HOL", "P_PLANE"}
if any(c not in supported or (a.arm and c.startswith("EXP_")) for c in cases):
    p.error("unsupported case for this configuration")
learn = ROOT.parents[1] / "learn"
gate = learn / "common/lpu_single_job.py"
worker = learn / "vmodel_main_icu_merge_20261201/scripts/v1_xsim.py"
if os.name != "nt" or not all(f.is_file() for f in (gate, worker)) or not shutil.which("xsim.bat"):
    p.error("use the LPU Windows checkout, shared admission/cache helpers and Vivado bin on PATH")
if a.scratch.resolve().drive.lower() != "d:":
    p.error("use the non-system D: scratch volume")
out = a.scratch / ("miu-weight-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f"))
out.mkdir(parents=True, exist_ok=False)
print("XSim results:", out, flush=True)
failed = []
for case in cases:
    top, src, params, runtime_case = target(a.m, a.t, a.arm, False, case)
    manifest = out / (top + ".f")
    # Match the existing cross-session cache: immutable ordered RTL, only
    # this testbench; neither directory names nor runtime CASE are cache keys.
    src = [f for f in src if not f.name.endswith("_tb.sv") or f.stem == top]
    manifest.write_text("".join(f.relative_to(ROOT).as_posix()+"\n" for f in src), encoding="ascii")
    marker = re.escape(("PASS weight case=" if case in WEIGHT_CASES else "PASS scope=DMA_boundary case=")+case+" ")
    cmd = [sys.executable, "-B", str(gate), str(out/case), sys.executable, "-B", str(worker),
           str(ROOT), "WORK", str(manifest), next(f.relative_to(ROOT).as_posix() for f in src if f.stem == top)]
    for key, value in params.items():
        cmd.extend(("--param", f"{key}={value}"))
    cmd.extend(("--arg", "CASE="+runtime_case, "--marker", marker))
    if subprocess.run(cmd, cwd=ROOT).returncode:
        failed.append(case)
        if not any((out/case).glob("attempt*/snapshot.txt")):
            print("Compilation/elaboration or admission failed; stop before retrying the same build.", flush=True)
            break
print("FAILED:", ", ".join(failed) or "none")
sys.exit(bool(failed))
