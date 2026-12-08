"""Audit the single VXM path; optionally compile one entry inside the shared job gate."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess

from check_mem_macro_sources import ROOT, filelist

PRODUCT = "rtl/filelist_product.f"
ICU = "rtl/icu/filelist_icu.f"
MANIFESTS = (PRODUCT, "sim/filelist_program_integrated.f", ICU, "sim/miu/filelist_system.f")


def sources(manifest):
    entries = filelist(manifest)
    if manifest == ICU:
        # This manifest explicitly requires the parent SoC libraries. Only
        # select VXM ICU and its two shared iMEM leaves from the ICU build.
        entries = ["rtl/core/lpu_pkg.sv", "rtl/common/lpu_sram.sv", "rtl/common/lpu_fifo.sv",
                   "rtl/vxm/lpu_vxm_math_pkg.sv"] + [
            p for p in entries if "/icu_vxm/" in p or Path(p).name in {
                "lpu_program_load_pkg.sv", "lpu_mem_imem_fetch.sv", "lpu_mem_local_imem.sv"}]
    if len(entries) != len(set(entries)):
        raise ValueError("duplicate source: "+manifest)
    return entries


def audit():
    owner = "rtl/icu/icu_vxm/lpu_vxm_subsystem.sv"
    defs = []
    forbidden = ("PROGRAM_VXM_"+"RAW96", "lpu_vxm_"+"compat_calendar", "compat_"+"issue_i")
    for area in ("rtl", "sim"):
        for path in (ROOT/area).rglob("*"):
            if path.suffix not in {".sv", ".svh", ".f"}:
                continue
            src = path.read_text(encoding="utf-8-sig")
            if any(x in src for x in forbidden):
                raise ValueError(f"retired path referenced: {path}")
            if area == "rtl" and re.search(r"^\s*module\s+lpu_vxm_subsystem\b", src, re.M):
                defs.append(path.relative_to(ROOT).as_posix())
    if defs != [owner]:
        raise ValueError(f"VXM ownership: {defs}")
    for manifest in (*MANIFESTS, "sim/filelist.f", "sim/filelist_vxm_log.f"):
        entries = sources(manifest)
        if entries.count(owner) != int(manifest != "sim/filelist_vxm_log.f"):
            raise ValueError("unexpected VXM source selection: "+manifest)
        print(f"{manifest}: {len(entries)} unique files")
    print("PASS single product VXM owner and no retired VXM references")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--compile", choices=MANIFESTS)
    args = p.parse_args()
    if not args.compile:
        audit()
    else:
        work = Path(os.environ["LPU_ATTEMPT"])
        (work/"sources.f").write_text("".join('"'+(ROOT/f).as_posix()+'"\n' for f in sources(args.compile)))
        cmd = [shutil.which("xvlog.bat"), "-sv", "-f", "sources.f"]
        proc = subprocess.run(cmd, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        log = proc.stdout.decode(errors="replace")
        (work/"xvlog-result.log").write_text(log, encoding="utf-8")
        raise SystemExit(proc.returncode or int(bool(re.search(r"(?im)^ERROR:|already declared|redefin(?:ed|ition)", log))))
