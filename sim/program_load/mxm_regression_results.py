"""Summarize admitted XSim attempts; reject old snapshots and missing PASS markers."""
import argparse
import hashlib
import json
import re
from pathlib import Path


def summarize(run_root):
    repo = Path(__file__).resolve().parents[2]
    rows, keys = [], set()
    count_elab = 0
    digests = {}
    for d in sorted(run_root.glob("*/attempt*")):
        cfg = d / "config.json"
        if not cfg.is_file():
            continue
        cfg_bytes = cfg.read_bytes()
        cfg_data = json.loads(cfg_bytes)
        invocation = json.loads((d/"invocation.json").read_text())
        key = hashlib.sha256(cfg_bytes).hexdigest()
        keys.add(key)
        changed = []
        for name, old in cfg_data["files"]:
            if name not in digests:
                file = repo/name
                digests[name] = hashlib.sha256(file.read_bytes()).hexdigest() if file.is_file() else None
            if digests[name] != old:
                changed.append(name)
        stage = d/"elab.log"
        count_elab += int(stage.is_file())
        log = d/"run.log"
        src = log.read_text(errors="replace") if log.is_file() else ""
        fatal = re.search(r"^(Fatal:|ERROR:).*", src, re.M)
        marker = re.search(r"^(PASS(?: |:).*|VXM_LOG TEST_PASS)$", src, re.M)
        status = ("FAIL" if fatal else "PASS" if marker and "$finish" in src else
                  "NO_VERDICT" if log.is_file() else "NOT_RUN")
        if not log.is_file():
            for fname in ("compile.log", "elab.log"):
                f = d/fname
                if f.exists():
                    fatal = re.search(r"^ERROR:.*", f.read_text(errors="replace"), re.M)
                    if fatal:
                        status = "BUILD_FAIL"
                        break
        rows.append(dict(case=d.parent.name, top=cfg_data["top"], params=invocation["params"],
                         plusargs=invocation["plusargs"], inputs=invocation["inputs"], revision=invocation["revision"],
                         attempt=d.name, status=status,
                         final_sources=not changed, changed=changed,
                         witness=(fatal or marker).group() if fatal or marker else "",
                         snapshot=key, elaborated=stage.is_file()))
    judged = [r for r in rows if r["final_sources"] and r["status"] in {"PASS", "FAIL"}]
    def suitekey(r):
        return (r["snapshot"], tuple(r["plusargs"]), tuple(r["inputs"]))
    distinct = {suitekey(r) for r in judged}
    failures = {suitekey(r) for r in judged if r["status"]=="FAIL"}
    return dict(final_cases=len(distinct), final_pass=len(distinct-failures), final_fail=len(failures),
                final_configs=len({r["snapshot"] for r in rows if r["final_sources"]}),
                final_elaborations=sum(r["elaborated"] for r in rows if r["final_sources"]),
                xsim_runs=sum(r["status"] in {"PASS", "FAIL", "NO_VERDICT"} for r in rows),
                configs=len(keys), elaborations=count_elab, rows=rows)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("run_root", type=Path)
    p.add_argument("--json", action="store_true")
    a = p.parse_args()
    report = summarize(a.run_root)
    if a.json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
    else:
        for r in report["rows"]:
            print("{case:20} {status:10} {fresh:6} {witness}".format(**r, fresh="FINAL" if r["final_sources"] else "OLDER"))
        print("FINAL cases={final_cases} pass={final_pass} fail={final_fail} configs={final_configs} elab={final_elaborations}".format(**report))
        print("ALL attempts: XSIM={xsim_runs} CONFIGS={configs} ELAB={elaborations}".format(**report))
