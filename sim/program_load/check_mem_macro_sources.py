"""Audit MEM macro/iMEM ownership, including RTL not selected by the product build."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
BASE = "rtl/icu/icu_mem/"
NAMES = {"lpu_mem_" + n for n in ("local_imem", "imem_fetch", "macro_decoder",
                                  "macro_scheduler", "macro_frontend", "local_imem_frontend")}


def filelist(name):
    result = []
    for line in (ROOT/name).read_text(encoding="utf-8-sig").splitlines():
        entry = line.partition("//")[0].partition("#")[0].strip()
        if entry.startswith("-f "):
            result.extend(filelist(entry[3:].strip()))
        elif entry:
            if not (ROOT/entry).is_file():
                raise ValueError(f"{name}: absent file {entry}")
            result.append(entry)
    return result


def main():
    declared = {name: [] for name in NAMES}
    for p in (ROOT/"rtl").rglob("*.sv"):
        s = re.sub(r"/\*[\s\S]*?\*/|//[^\n]*", "", p.read_text(encoding="utf-8-sig"))
        for n in re.findall(r"^\s*module\s+(\w+)", s, re.M):
            if n in declared:
                declared[n].append(p.relative_to(ROOT).as_posix())
    expected = {n: [BASE+n+".sv"] for n in NAMES}
    if declared != expected:
        raise ValueError(f"MEM ownership mismatch: {declared}")
    canonical = {paths[0] for paths in expected.values()}
    for name, required in (("rtl/filelist_product.f", canonical),
                           ("sim/filelist.f", canonical),
                           ("sim/filelist_program_integrated.f", canonical),
                           ("rtl/icu/filelist_icu.f", canonical),
                           ("sim/miu/filelist_system.f", canonical),
                           ("sim/filelist_vxm_log.f", set())):
        entries = filelist(name)
        if len(entries) != len(set(entries)) or (canonical & set(entries)) != required:
            raise ValueError(f"{name}: duplicate, missing, or unexpected MEM source")
        owners = [p for p in entries if p.endswith("/lpu_mem_subsystem.sv")]
        expected_owner = ([BASE+"lpu_mem_subsystem.sv"] if name == "rtl/icu/filelist_icu.f"
                          else ["rtl/mem/lpu_mem_subsystem.sv"] if required else [])
        if owners != expected_owner:
            raise ValueError(f"{name}: MEM subsystem selection changed: {owners}")
        print(f"{name}: {len(entries)} unique paths, {len(canonical.intersection(entries))} MEM sources")
    print("PASS unique declarations for all six MEM modules; subsystem selection unchanged")


if __name__ == "__main__":
    main()
