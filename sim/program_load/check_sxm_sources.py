"""Check product ownership. The historical sxm_native Triangle archive is not a product library."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
from check_mem_macro_sources import ROOT, filelist

ORDER = ["lpu_sxm_"+n for n in ("local_imem","imem_fetch","macro_decoder","macro_scheduler",
                                  "macro_frontend","local_imem_frontend","subsystem")]
ENTRIES = ["rtl/icu/icu_sxm/"+m+".sv" for m in ORDER]
RETIRED = ("lpu_sxm_"+"fifo_frontend", "lpu_sxm_"+"native_", "lpu_"+"native_issue_calendar")
MANIFESTS = ("rtl/filelist_product.f","sim/filelist_program_integrated.f",
             "rtl/icu/filelist_icu.f","sim/miu/filelist_system.f")
def audit():
    defs={}; all_sxm={}
    for f in (ROOT/"rtl").rglob("*.sv"):
        src=re.sub(r"/\*[\s\S]*?\*/|//[^\n]*","",f.read_text(encoding="utf-8-sig"))
        for name in re.findall(r"(?m)^\s*(?:module|package)\s+(\w+)",src):
            if "sxm" not in name.lower():continue
            all_sxm.setdefault(name,[]).append(f)
            if not name.startswith("lpu_sxm_"):continue
            if name in defs:raise ValueError((name,defs[name],f))
            defs[name]=f.relative_to(ROOT).as_posix()
    assert all(defs[m]==f for m,f in zip(ORDER,ENTRIES))
    for area in ("rtl","sim","scripts"):
        for f in (ROOT/area).rglob("*"):
            if f.suffix not in (".sv",".svh",".f",".py") or "sxm_native" in f.parts:continue
            if any(x in f.read_text(encoding="utf-8-sig") for x in RETIRED):raise ValueError(f)
    for m in (*MANIFESTS,"sim/filelist.f"):
        paths=filelist(m)
        assert [f for f in paths if f.startswith("rtl/icu/icu_sxm/")]==ENTRIES,m
        assert len(paths)==len(set(paths)),m
    duplicates={n:fs for n,fs in all_sxm.items() if len(fs)>1}
    archived=(ROOT/"rtl/sxm_native").resolve()
    assert all(all(archived in f.resolve().parents for f in fs) for fs in duplicates.values()),duplicates
    prod=set(filelist(MANIFESTS[0]))
    assert not any(str(p.relative_to(ROOT).as_posix()) in prod for fs in duplicates.values() for p in fs)
    print(f"Archive only: {len(duplicates)} duplicated Triangle names; none compiled in product")
    print(f"PASS {len(defs)} unique lpu_sxm declarations, seven canonical ICU files, no retired reference")
def main():
    p=argparse.ArgumentParser();p.add_argument("--compile", choices=MANIFESTS);arg=p.parse_args()
    if arg.compile is None:return audit()
    paths=filelist(arg.compile)
    if arg.compile==MANIFESTS[2]:
        paths=["rtl/common/lpu_sram.sv","rtl/common/lpu_fifo.sv","rtl/sxm/lpu_sxm_stream_boundary.sv",
               "rtl/sxm/lpu_sxm_fifo_execution.sv"]+[f for f in paths if f in ENTRIES or f.endswith("/lpu_program_prime_window.sv")]
    dest=Path(os.environ["LPU_ATTEMPT"])
    (dest/"sources.f").write_text("".join('"'+(ROOT/f).as_posix()+'"\n' for f in paths))
    proc=subprocess.run([shutil.which("xvlog.bat"),"-sv","-f","sources.f"],cwd=dest,capture_output=True)
    data=proc.stdout+proc.stderr;(dest/"compile.log").write_bytes(data)
    raise SystemExit(proc.returncode or int(bool(re.search(rb"(?im)^ERROR:|already declared|redefinition",data))))
if __name__=="__main__":main()
