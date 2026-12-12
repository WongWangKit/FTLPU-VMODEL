"""Read-only audit of a B-Parallel XSim run, including intermediate snapshots.
Usage: python -B sim/miu/bparallel_results.py D:/LPU-scratch/<run> > report.json
A marker alone is not PASS: require a successful runner exit, no simulator
fatal and a snapshot. Report source freshness separately. No snapshot traversal.
"""
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
OUT = Path(sys.argv[1]).resolve()
digests = {}
def digest(p):
    if p not in digests:
        digests[p] = hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None
    return digests[p]

def walk(d):
    if d.name.startswith("attempt") and (d/"invocation.json").is_file():
        yield d
        return
    for p in d.iterdir():
        if p.is_dir() and p.name not in {"xsim.dir", ".Xil", "slanglib", "slangdeps"} and not p.is_symlink():
            yield from walk(p)

cases = []
for d in sorted(walk(OUT)):
    v = json.loads((d/"invocation.json").read_text())
    cfg = json.loads((d/"config.json").read_text()) if (d/"config.json").exists() else {}
    stale = [f for f,h in cfg.get("files", []) if digest(ROOT/f) != h]
    s = (d/"run.log").read_text(errors="replace") if (d/"run.log").exists() else ""
    mark = re.search(v["marker"], s, re.M)
    stop = re.search(r"^(Fatal:|ERROR:|Error:).*$", s, re.M)
    admit = d.parent/"admission.jsonl"
    events = [json.loads(l) for l in admit.read_text().splitlines() if l.strip()] if admit.exists() else []
    num = int(d.name.removeprefix("attempt"))
    runs = [i for i,e in enumerate(events) if e.get("state")=="start"]
    group = events[runs[num-1]:(runs[num] if num < len(runs) else len(events))] if 0 < num <= len(runs) else []
    last = group[-1] if group else {}
    finished = last.get("state") == "exit"
    snap = (d/"snapshot.txt").read_text().splitlines()[0] if (d/"snapshot.txt").exists() else None
    state = ("REQUEUED" if last.get("state")=="requeue" else "FAIL" if stop or (finished and last.get("code") != 0)
             else "PASS" if finished and mark and snap else "NO_MARKER" if finished else "PENDING")
    cases.append(dict(path=str(d.relative_to(OUT)), top=Path(v["tb"]).stem, params=v["params"], args=v["plusargs"],
                      status=state, changed_inputs=stale, changed_rtl=[f for f in stale if Path(f).parts[0]=='rtl'], snapshot=snap, elaborated=(d/"elab.cmd").exists(),
                      result=stop.group() if stop else next((l for l in reversed(s.splitlines()) if mark and (re.search(v["marker"],l) or l.startswith("PASS "))),"")))
def casekey(c):
    return (c["top"],tuple(c["params"]),tuple(c["args"]))
def configkey(c):
    return (c["top"],tuple(c["params"]))
passed = [c for c in cases if c["status"]=="PASS"]
print(json.dumps(dict(cases=cases, status=dict(Counter(c["status"] for c in cases)),
    unique_cases_with_attempts=len({casekey(c) for c in cases}),
    unique_cases_passed_any_revision=len({casekey(c) for c in passed}),
    unique_cases_passed_current_rtl=len({casekey(c) for c in passed if not c["changed_rtl"]}),
    unique_cases_passed_current_rtl_and_tb=len({casekey(c) for c in passed if not c["changed_inputs"]}),
    top_parameter_configurations=len({configkey(c) for c in cases}),
    distinct_snapshot_keys=len({c["snapshot"] for c in cases if c["snapshot"]}),
    elaboration_attempts=sum(c["elaborated"] for c in cases)), indent=2))
