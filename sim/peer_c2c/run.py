"""Run the fixed-peer product regression with Vivado XSim 2023.2 on Windows."""
import argparse
import shutil
import subprocess
from pathlib import Path

ap = argparse.ArgumentParser(__doc__)
ap.add_argument("--suite", choices=("dma", "t4", "t5"), required=True)
ap.add_argument("--bytes", type=int, choices=(16, 32), required=True)
ap.add_argument("--out", type=Path, required=True, help="new scratch directory")
opt = ap.parse_args()
vm = Path(__file__).resolve().parents[2]
fixtures = Path(__file__).resolve().parent / "fixtures"
out = opt.out.resolve()
out.mkdir(parents=True, exist_ok=False)
size = opt.bytes
rows = {16: 1024, 32: 8192}[size]
pair = opt.suite == "t5"
sources = [vm / line for line in (vm / "sim/filelist_program_integrated.f").read_text().splitlines() if line]
sources.append(vm / "sim/program_load/shared_dma_system_tb.sv")
if pair:
    sources.append(vm / "sim/program_load/peer_pair_system_tb.sv")
(out / "files.prj").write_text("".join(f'sv work "{p.as_posix()}"\n' for p in sources))
(out / "gold.hex").write_text("00\n" * (42 * size))
for name in (("a.hex", "a.queues", "b.hex", "b.queues") if pair else ("imem.hex", "queues.txt")):
    shutil.copyfile(fixtures / name, out / name)

def job(stage, tool, args):
    script = out / "launch.cmd"
    script.write_text("@echo off\n" + tool + " " + " ".join(f'"{x}"' for x in args) + "\n")
    path = out / (stage + ".log")
    with path.open("w") as log:
        subprocess.run(["cmd", "/d", "/c", "launch.cmd"], cwd=out, stdout=log,
                       stderr=subprocess.STDOUT, timeout=1800, check=True)
    s = path.read_text(errors="replace")
    if "Fatal:" in s or "ERROR:" in s:
        raise RuntimeError(path)
    return s

job("compile", "xvlog.bat", ["--prj", "files.prj"])
tb = "peer_pair_system_tb" if pair else "shared_dma_system_tb"
params = [f"V={size}", f"ROWS={rows}"] if pair else [
    f"V={size}", f"PRODUCT_ROWS={rows}", "PRODUCT_COLUMNS=52", "BG_TEST=1", "PAGE_TEST=1"]
if opt.suite == "t4":
    params += ["PEER_TEST=1", "PEER_FULL=1"]
args = [x for value in params for x in ("--generic_top", value)]
s = job("elab", "xelab.bat", [f"work.{tb}", *args, "-O0", "--mt", "off",
                              "--timescale", "1ns/1ps", "-s", "peer"])
if "Built simulation snapshot peer" not in s:
    raise RuntimeError("No runnable product snapshot")
for k in {"dma": range(32, 38), "t4": range(40, 50), "t5": range(50, 57)}[opt.suite]:
    s = job(f"case{k}", "xsim.bat", ["peer", "-runall", "-testplusarg",
            f"CASE={k}", "-testplusarg", "GOLD=gold.hex"])
    marker = ("T5 GUARDED" if k in (54, 55) else "T5 PASS") if pair else "PASS shared DMA"
    matches = [l for l in s.splitlines() if l.startswith(marker + f" V={size} ") and f"case={k} " in l]
    if len(matches) != 1:
        raise RuntimeError(f"No unique completion marker: {out}/case{k}.log")
    print(matches[0], flush=True)
