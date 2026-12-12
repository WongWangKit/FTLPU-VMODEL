"""Elaborate and inspect actual hierarchy. No simulation, synthesis or HDL edits."""
import argparse
import hashlib
import json
import re
import os
from pathlib import Path
import subprocess
import sys

from run_vcs import ROOT, files, matrix, target

def tree_inventory():
    # Check declared identities, not just duplicated path strings in one manifest.
    defs = {}
    for path in sorted((ROOT/"rtl").rglob("*")):
        if path.suffix not in {".sv", ".svh", ".v", ".vh"}: continue
        code = re.sub(r"/\*[\s\S]*?\*/|//[^\n]*", "", path.read_text(encoding="utf-8-sig"))
        if re.search(r"\bMIU_MODE\b", code): raise ValueError(f"retired parameter: {path}")
        for name in re.findall(r"\b(?:module|package)\s+(?:(?:automatic|static)\s+)?([\w$]+)", code):
            if name in defs: raise ValueError(f"duplicate {name}: {defs[name]}, {path}")
            defs[name] = str(path.relative_to(ROOT))
    return defs

def command(case,workload):
    import pyslang as s
    m,t,arm=case
    top,src,params,_=target(m,t,arm,False,workload)
    new=top=="miu_system_tb"
    args=" ".join(f"-G {k}={v}" for k,v in params.items())+" "+" ".join(p.relative_to(ROOT).as_posix() for p in src)
    d=s.driver.Driver();d.addStandardArgs()
    if not (d.parseCommandLine(f"slang --timescale 1ns/1ps --top {top} "+args) and
            d.processOptions() and d.parseAllSources()):return 1
    c=d.createCompilation();d.reportCompilation(c,False)
    if not d.reportDiagnostics(False):return 1
    if new:
        b=c.getRoot().topInstances[0].body
        ni=2 if m==4 else 4;w={4:6,6:8,8:10}[m];rx=0
        def parm(path):
            obj=b.lookupName(path)
            if obj is None:raise ValueError("missing elaborated hierarchy "+path)
            return int(str(obj.value))
        # Check the sizes that actually reach the selected product top, not only cfg functions.
        for port,width in {"miu_iwords_o":ni*256,"miu_iaddr_o":ni*17,"miu_isolated_o":m,
                "mreq":2*w,"mret":2*w,"mbank":2*w*7,"mstream":2*w*5,"mrow":2*w*15,
                "mdin":2*w*t*64,"mdout":2*w*t*64,"miu_events_o":64,"qctl_queue_active_o":228}.items():
            obj=b.lookupName("dut."+port)
            if obj is None or obj.type.bitWidth!=width:raise ValueError("product interface width: "+port)
        if parm("dut.u_miu_planes.NI")!=ni or parm("dut.u_miu_planes.ND")!=m:raise ValueError("engine counts")
        if str(b.lookupName("MOD_OK").value) not in ("1'b1","1"):raise ValueError("folded modulo self-check")
        for i in range(ni):
            if parm(f"dut.u_program_distribute.g_lane[{i}].relay.RELAY_COUNT")!=7 or parm(f"dut.u_program_distribute.g_lane[{i}].relay.BUFFER_DEPTH")!=2:
                raise ValueError("instruction relay geometry")
            if b.lookupName(f"dut.u_program_load.g_lane[{i}].path") is None:raise ValueError("missing instruction byte path")
        if parm("dut.u_miu_planes.Q")!=(832 if t==2 else 384):raise ValueError("target Q propagation")
        contexts=0
        for i in range(m):
            contexts+=parm(f"dut.u_miu_planes.g_mover[{i}].loads.C")
            if parm(f"dut.u_miu_planes.g_mover[{i}].mover.MEM_SLOTS")!=16+t:raise ValueError("native wave depth")
            for plane,expected in enumerate([16,64,128]):
                depth=parm(f"dut.u_miu_planes.reads.g_port[{i}].g_plane[{plane}].pool.DEPTH")
                if depth!=expected:raise ValueError("port RX pool geometry")
                rx+=depth*32
        if contexts!=2*w:raise ValueError("not all native streams have a descriptor context")
        if (b.lookupName("dut.u_miu_planes.weight.g_hw_expert.u_expert") is not None)!=bool(not arm):
            raise ValueError("expert route was not specialized")
        for h in range(2):
            if b.lookupName(f"dut.gen_hemisphere[{h}].u_half.gen_sxm_execution.u_sxm_subsystem.g_queue[1].u_frontend.u_imem") is None:
                raise ValueError("missing permute iMEM")
            path=f"dut.gen_hemisphere[{h}].u_half.u_mem_subsystem.multi_wave.waves_i"
            if parm(path+".L")!=w or parm(path+".S")!=16+t:raise ValueError("hemisphere wave geometry")
            for tail in ("u_mem_subsystem.gen_bank[0].target.u_imem","g_queue[4].g_mxm_frontend.target.u_imem"):
                if b.lookupName(f"dut.gen_hemisphere[{h}].u_half."+tail) is None:raise ValueError("missing physical iMEM "+tail)
        if parm("dut.gen_vxm_execution.u_vxm_subsystem.IL")!=ni//2 or str(b.lookupName("dut.u_peer_subsystem.RING_ONLY").value)!="1'b1":
            raise ValueError("central VXM and peer specialization")
        print(f"STATIC M={m} T={t} ARM={arm} I={ni} D={m} D_contexts={contexts} W/hem={w} RX={rx//1024} KiB")
    return 0

if __name__=="__main__":
    p=argparse.ArgumentParser(__doc__)
    p.add_argument("--out",type=Path);p.add_argument("--one",type=int,nargs=3);p.add_argument("--case",default=None)
    a=p.parse_args();os.chdir(ROOT)
    if a.one:sys.exit(command(a.one,a.case or ("W1" if a.one[0] else "30")))
    if not a.out:p.error("--out NEW_SCRATCH_DIR required")
    out=a.out.resolve();out.mkdir(parents=True,exist_ok=False)
    results={};src=set();visited=set()
    tasks=[(m,t,arm,old,cases) for m,t,arm,old,cases in matrix()]
    product=files("rtl/filelist_product.f")
    (out/"rtl-inventory.json").write_text(json.dumps(tree_inventory(),indent=2))
    if len(product)!=len(set(product)) or any(files(p)!=product for p in ("sim/filelist.f","sim/filelist_program_integrated.f")):
        raise ValueError("stale or duplicated product manifest")
    src.update(ROOT/p for p in ("sim/miu/run_vcs.py","sim/miu/static_check.py","sim/miu/filelist_system.f",
               "sim/miu/filelist.f","rtl/filelist_product.f","sim/filelist_program_integrated.f","sim/filelist.f"))
    src.update((ROOT/"sim/miu/fixtures").glob("*.hex"));src.update((ROOT/"sim/peer_c2c/fixtures").glob("*"))
    src.update((ROOT/"rtl").rglob("*.svh"))
    for m,t,arm,old,cases in tasks:
        for case in cases:src.update(target(m,t,arm,old,case)[1])
    def digests():return {str(p.relative_to(ROOT)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(src) if p.is_file()}
    before=digests()
    for m,t,arm,old,cases in tasks:
        for case in cases:
            top,paths,params,_=target(m,t,arm,old,case);src.update(paths)
            key=top,tuple(params.items()),case=="31"
            if key in visited:continue
            visited.add(key)
            name=f"{top}_M{m}_T{t}_ARM{arm}_{case}";log=out/(name+".log")
            with log.open("w") as f:
                rc=subprocess.run([sys.executable,"-B",__file__,"--one",str(0 if old else m),str(t),str(arm),
                                   "--case",case],cwd=ROOT,stdout=f,stderr=subprocess.STDOUT).returncode
            results[name]=rc;print(name,"PASS" if not rc else "FAIL",flush=True)
    if before!=digests():raise ValueError("source or reference fixture changed during static checks")
    (out/"manifest.json").write_text(json.dumps(dict(scope="static elaboration only; no simulations",matrix=results,
        planned_runs=sum(len(item[-1]) for item in tasks),sha256=before),indent=2))
    sys.exit(int(any(results.values())))
