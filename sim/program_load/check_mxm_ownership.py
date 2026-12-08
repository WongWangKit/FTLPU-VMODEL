"""Check definitions in the source tree (including files outside the product list)."""
from pathlib import Path
import re
from collections import defaultdict

ROOT = Path(__file__).resolve().parents[2]
def hdl(path):
    return re.sub(r"/\*[\s\S]*?\*/|//[^\n]*", "", path.read_text(encoding="utf-8-sig"))
def check():
    definitions = defaultdict(list)
    for f in (ROOT / "rtl").rglob("*.sv"):
        for name in re.findall(r"^\s*(?:module|package)\s+(\w+)", hdl(f), re.M):
            if "mxm" in name.lower():
                definitions[name].append(f.relative_to(ROOT).as_posix())
    for name, sites in sorted(definitions.items()):
        if len(sites) != 1:
            raise ValueError(f"duplicate {name}: {sites}")
    retired = re.compile(r"\b(?:LEGACY_MXM|LEGACY_VECTOR_ARRAY|PROGRAM_NATIVE_(?:WEIGHT|PARAM|DEQUANT|COMPUTE|BACKEND)|lpu_slice_(?:issue_frontend|imem(?:_fetch)?)|lpu_five_macro_\w+|lpu_mxm_(?:issue_queue|local_coordinator|slice|legacy_control))\b")
    for sub in ("rtl", "sim"):
        for f in (ROOT/sub).rglob("*"):
            if f.suffix in {".sv", ".svh", ".f"}:
                found = retired.search(hdl(f))
                if found:
                    raise ValueError(f"{f}: retired symbol {found.group()}")
    top = hdl(ROOT / "rtl/lpu_top.sv")
    block = top.split("begin : gen_vxm_execution", 1)[1].split("endgenerate", 1)[0]
    forbidden = r"\b(?:lpu_mxm_\w+|PROGRAM_MXM_IMEM_DEPTH|LEGACY_MXM|LEGACY_VECTOR_ARRAY|icu_mxm)\b"
    for p,s in [("top VXM", block)] + [(str(f), hdl(f)) for f in (ROOT/"rtl/icu/icu_vxm").rglob("*.sv")]:
        if re.search(forbidden, s, re.I):
            raise ValueError(f"{p}: {re.findall(forbidden,s,re.I)}")
    for f in ["rtl/filelist_product.f","rtl/icu/filelist_icu.f","sim/filelist.f",
              "sim/filelist_program_integrated.f","sim/filelist_vxm_log.f"]:
        paths = [p.strip() for p in (ROOT/f).read_text().splitlines() if p.strip() and not p.lstrip().startswith(("#","//"))]
        if len(set(p.casefold() for p in paths)) != len(paths) or not all((ROOT/p).is_file() for p in paths):
            raise ValueError(f"missing or duplicate path: {f}")
        syms = {}
        for p in paths:
            for n in re.findall(r"^\s*(?:module|package)\s+(\w+)", hdl(ROOT/p), re.M):
                if n in syms: raise ValueError(f"{f}: {n} in both {syms[n]} and {p}")
                syms[n] = p
        print(f"{f}: {len(paths)} files, {len(syms)} unique definitions")
    print(f"PASS: {len(definitions)} unique MXM symbols; no MXM dependencies in either VXM top branch or the VXM ICU directory")
if __name__=="__main__":
    check()
