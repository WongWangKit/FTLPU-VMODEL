"""Check or regenerate flat legacy lists for consumers without -f support."""
import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "rtl/filelist_product.f"
MIRRORS = ("sim/filelist.f", "sim/filelist_program_integrated.f")


def check(write=False):
    source = SOURCE.read_bytes()
    paths = source.decode("utf-8-sig").splitlines()
    if len(paths) != len(set(paths)) or any(
        not p.startswith("rtl/") or not (ROOT / p).is_file() for p in paths
    ):
        raise ValueError("product manifest is not flat, unique and complete")
    for name in MIRRORS:
        target = ROOT / name
        if write:
            target.write_bytes(source)
        if target.read_text(encoding="utf-8-sig").splitlines() != paths:
            raise ValueError(f"{name} drift; run python scripts/product_filelists.py --write")
    print(f"PASS product manifest: {len(paths)} ordered files, {len(MIRRORS)} mirrors")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="replace both generated mirrors")
    check(parser.parse_args().write)
