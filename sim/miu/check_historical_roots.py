"""Static binding check for reference roots outside the MIU product filelist."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

from run_vcs import ROOT, files

TOPS = ("sxm_20261109_compatible_core", "lpu_icu_mem_subsystem", "program_eventslots_tb")


def compile_top(top):
    import pyslang as slang
    if top == TOPS[0]:
        src = files("rtl/sxm_native/test/triangle_20261109/baseline.f")
    else:
        icu = [ROOT/p for p in (ROOT/"rtl/icu/filelist_icu.f").read_text().splitlines()
               if p.strip() and not p.startswith("#")]
        # The isolated ICU is a library: its SoC supplies MEM/SRF primitives.
        ext = [ROOT/p for p in ("rtl/integration/lpu_mem_command_adapter.sv", "rtl/integration/lpu_mem_srf_command_integration.sv",
               "rtl/mem/lpu_mem_hemisphere.sv")]
        src = list(dict.fromkeys(files("rtl/filelist_product.f") + icu + ext))
        if top.endswith("_tb"):
            if top == "program_eventslots_tb":
                src.append(ROOT / "sim/dist/qctl_fixture.sv")
            src.append(ROOT / ("sim/program_load/" + top + ".sv"))
    d = slang.driver.Driver()
    d.addStandardArgs()
    args = " ".join(f.relative_to(ROOT).as_posix() for f in src)
    if not (d.parseCommandLine(f"slang --timescale 1ns/1ps --top {top} {args}") and
            d.processOptions() and d.parseAllSources()):
        return 1
    c = d.createCompilation()
    d.reportCompilation(c, False)
    return int(not d.reportDiagnostics(False))


if __name__ == "__main__":
    p = argparse.ArgumentParser(__doc__)
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--out", type=Path)
    g.add_argument("--top", choices=TOPS)
    a = p.parse_args()
    if a.top:
        sys.exit(compile_top(a.top))
    a.out.mkdir(parents=True, exist_ok=False)
    results = {}
    for top in TOPS:
        with (a.out/(top+".log")).open("w") as f:
            results[top] = subprocess.run([sys.executable, "-B", __file__, "--top", top],
                cwd=ROOT, stdout=f, stderr=subprocess.STDOUT).returncode
    (a.out/"result.json").write_text(json.dumps(results, indent=2))
    sys.exit(any(results.values()))
