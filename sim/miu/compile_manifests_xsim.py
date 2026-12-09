"""Compile each cutover manifest through the Windows machine-wide admission gate."""
import datetime
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

from run_vcs import ROOT, files

MANIFESTS = ("rtl/filelist_product.f", "sim/miu/filelist_system.f",
             "rtl/sxm_native/test/triangle_20261109/baseline.f",
             "sim/program_load/filelist_legacy_units.f")


def compile_one(manifest):
    out = Path(os.environ["LPU_ATTEMPT"]).resolve()
    sources = files(manifest)
    if manifest.endswith("filelist_legacy_units.f"):
        sources = files(MANIFESTS[0]) + sources
    if len(set(sources)) != len(sources):
        raise ValueError("duplicate source in " + manifest)
    prj = out / "ordered.prj"
    prj.write_text("".join(f'sv work "{f.as_posix()}"\n' for f in sources), encoding="utf-8")
    hashes = {f.relative_to(ROOT).as_posix(): hashlib.sha256(f.read_bytes()).hexdigest() for f in sources}
    cmd = [shutil.which("xvlog.bat"), "--prj", str(prj)]
    with (out / "console.log").open("w") as log:
        rc = subprocess.run(cmd, cwd=out, stdout=log, stderr=subprocess.STDOUT).returncode
    if any(hashlib.sha256(f.read_bytes()).hexdigest() != hashes[f.relative_to(ROOT).as_posix()] for f in sources):
        raise ValueError("working tree changed during compilation")
    (out / "compile.json").write_text(json.dumps(dict(manifest=manifest, command=cmd, rc=rc, sha256=hashes), indent=2))
    return rc


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] in MANIFESTS and os.getenv("LPU_ATTEMPT"):
        sys.exit(compile_one(sys.argv[1]))
    if len(sys.argv) != 1 or os.name != "nt" or not shutil.which("xvlog.bat"):
        sys.exit("run without arguments on the LPU Windows host with Vivado on PATH")
    out = Path("D:/LPU-scratch") / ("miu-manifests-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f"))
    gate = ROOT.parents[1] / "learn/common/lpu_single_job.py"
    print(out, flush=True)
    failure = False
    for manifest in MANIFESTS:
        rc = subprocess.run([sys.executable, "-B", str(gate), str(out / Path(manifest).stem),
                             sys.executable, "-B", __file__, manifest], cwd=ROOT).returncode
        print(manifest, "FAIL" if rc else "PASS", flush=True)
        failure |= bool(rc)
    sys.exit(failure)
