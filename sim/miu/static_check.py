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
    new=top=="dist_system_tb"
    args=" ".join(f"-G {k}={v}" for k,v in params.items())+" "+" ".join(p.relative_to(ROOT).as_posix() for p in src)
    d=s.driver.Driver();d.addStandardArgs()
    if not (d.parseCommandLine(f"slang --timescale 1ns/1ps --top {top} "+args) and
            d.processOptions() and d.parseAllSources()):return 1
    c=d.createCompilation();d.reportCompilation(c,False)
    if not d.reportDiagnostics(False):return 1
    if new:
        b=c.getRoot().topInstances[0].body.lookupName("g_node[0].node.dut").body
        def parm(path):
            obj=b.lookupName(path)
            if obj is None:raise ValueError("missing elaborated hierarchy "+path)
            return int(str(obj.value))
        for pin,width in {"miu_iwords_o":1024,"i_arvalid_o":4,"peer_tx_valid_o":4,
                  "miu_isolated_o":20,"miu_events_o":64,"qctl_queue_active_o":228}.items():
            if b.lookupName(pin).type.bitWidth!=width:raise ValueError(pin)
        for i in range(4):
            if parm(f"u_program_distribute.g_lane[{i}].relay.RELAY_COUNT")!=7:raise ValueError("relay")
            if b.lookupName(f"u_program_load.g_lane[{i}].path") is None:raise ValueError("byte path")
            if b.lookupName(f"g_peer[{i}].u_port.u_peer_subsystem") is None:raise ValueError("P")
        for i in range(16):
            path=f"u_data.g_port[{i}].port_i"
            if parm(path+".O_R")!=24 or parm(path+".O_W")!=16:raise ValueError(path)
        for h in range(2):
            for tail in ("u_mem_subsystem.gen_bank[0].target.u_imem","g_queue[4].g_mxm_frontend.target.u_imem",
                         "u_mem_subsystem.u_native_transport","gen_sxm_execution.u_sxm_subsystem.g_queue[1].u_frontend.u_imem"):
                if b.lookupName(f"gen_hemisphere[{h}].u_half."+tail) is None:raise ValueError(tail)
        if parm("gen_vxm_execution.u_vxm_subsystem.IL")!=2:raise ValueError("VXM")
        # Report actual elaborated instances, not pattern matches in HDL.
        # Compress repeated leaves by module, retaining one path for each.
        from collections import Counter
        counts, sample = Counter(), {}
        def on_instance(node):
            name=node.definition.name
            counts[name]+=1
            if name not in sample:sample[name]=node.hierarchicalPath
        b.visit(lookup_table={s.ast.SymbolKind.Instance:on_instance})
        for name in sorted(counts):
            print("INSTANCE",name,counts[name],sample[name])
        for name, count in {"lpu_dma_data_port":16,"lpu_dma_native_transport":2,
                            "lpu_peer_subsystem":4,"lpu_qctl_station":14,
                            "lpu_program_read_burst":4,"lpu_dma_bank_group_arbiter":26,
                            "lpu_qctl_mem_transport":208,"lpu_qctl_controller":228}.items():
            if counts[name]!=count:raise ValueError((name,counts[name],count))
        print(f"STATIC T={t} ARM={arm} 4I+16D+4P")
    return 0

if __name__=="__main__":
    p=argparse.ArgumentParser(__doc__)
    p.add_argument("--out",type=Path);p.add_argument("--one",type=int,nargs=3);p.add_argument("--case",default=None)
    a=p.parse_args();os.chdir(ROOT)
    if a.one:sys.exit(command(a.one,a.case or "SYSTEM"))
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
