"""Licensed Linux host: guarded manual VCS build/run. --plan never invokes VCS."""
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
P0 = {"30":"P0 BOUNDS", "32":"P0 FLOW", "33":"P0 TAIL", "34":"P0 ID",
      "35":"INDEXED", "36":"EXPERT", "37":"RECOVER"}
WEIGHT_CASES = ("BG_PAR","BG_EXPIRE","EXP_PAR","EXP_CROSS","EXP_SERIAL","EXP_BAD","EXP_RERR")
CASES = ("W1","W2","W3","W3_PREFILL","W4","W4_PAR","W4_INDEX","W5_REF","W5","W5_COMPARE","DATA_ERR","D_ORDER","I_RECOVERY","QCTL","P_PLANE","P_PAIR","BALANCE","HOL")+WEIGHT_CASES
P0["31"]="P0 DRIVER"
PEER={str(i) for i in (*range(40,50),*range(50,57))}
# Preserve the original program_load/run.py compile parameters and case numbers.
PROG={}
for w,d in ((64,1),(128,3),(256,3),(512,16)):
    for k in range(6):
        PROG[f"transport{w}-{k}"]=("program_transport_tb",{"DMA_DATA_WIDTH":w,"FIFO_DEPTH":d},str(k))
for name,n in (("system",3),("mem_native",6),("frontends",2),("mem_subsystem",1),
               ("axi_read",1),("prime_window",1),("epoch",1),("qctl",1),("route",1),("eventslots",1)):
    for k in range(n):PROG[f"{name}-{k}"]=(f"program_{name}_tb",{},str(k))
for name in ("mem_load_edges","mem_prefix","mxm_long","qctl_bounds","qctl_packet","qctl_phase",
             "raw_decode","relay_broadcast","shared_axi_contention","skew_commit","sram_r1","vxm_eight","vxm_fp16"):
    PROG["unified_"+name]=("unified_"+name+"_tb",{},"0")

for name in ("compiled160","disabled160"):
    PROG[name]=PROG["unified_mem_prefix"]

def target(m,t,arm,legacy,case):
    if not legacy:
        if case in WEIGHT_CASES:
            return ("miu_weight_parallel_tb",files("sim/miu/filelist.f")+
                    [ROOT/"sim/miu/ddr4_dual_channel.sv",ROOT/"sim/miu/miu_weight_parallel_tb.sv"],
                    dict(M=m,T=t,ARM=arm),case)
        top={"BALANCE":"miu_qos_tb","HOL":"miu_qos_tb","P_PAIR":"miu_peer_pair_tb","W5_COMPARE":"miu_hol_pair_tb"}.get(case,"miu_system_tb")
        return top,files("sim/miu/filelist_system.f"),dict(M=m,T=t,ARM=arm),case
    src=files("sim/filelist_program_integrated.f")
    path=ROOT/"sim/program_load"
    if case in PROG:
        top,params,k=PROG[case]
        return top,src+[path/(top+".sv")],params,k
    src.append(path/"shared_dma_system_tb.sv");v=8*t;rows=1024 if t==2 else 8192
    if case in PEER and int(case)>=50:
        return "peer_pair_system_tb",src+[path/"peer_pair_system_tb.sv"],dict(V=v,ROWS=rows),case
    params=dict(V=v,PAGE_TEST=1,BG_TEST=1,PRODUCT_ROWS=rows,PRODUCT_COLUMNS=52)
    if case in PEER:params.update(PEER_TEST=1,PEER_FULL=1)
    return "shared_dma_system_tb",src,params,case

def matrix():
    for m in (4,6,8):
        for t in (2,4):
            yield m,t,0,False,list(CASES)
            yield m,t,1,False,["W1","W4","W4_PAR","QCTL","P_PAIR","BG_PAR","BG_EXPIRE"]
    for t in (2,4):yield 6,t,0,True,sorted(P0.keys()|PEER)
    # Historical program benches have fixed product geometry. Run them once, not twice.
    yield 6,4,0,True,list(PROG)

def files(name):
    result = []
    for line in (ROOT / name).read_text().splitlines():
        line = line.partition("//")[0].strip()
        if not line: continue
        if line.startswith("-f "): result.extend(files(line[3:].strip()))
        else:
            src = ROOT / line
            if not src.is_file(): raise SystemExit(f"missing source: {src}")
            result.append(src)
    return result

def sample():
    def cpu():
        v = list(map(int, Path("/proc/stat").read_text().splitlines()[0].split()[1:9]))
        return sum(v), v[3]+v[4]
    t0,i0=cpu();time.sleep(1);t1,i1=cpu()
    if t1<=t0: raise RuntimeError("no CPU counter progress")
    m = {line.split(":")[0]:int(line.split()[1]) for line in Path("/proc/meminfo").read_text().splitlines()}
    return 100*(1-(i1-i0)/(t1-t0)),100*(1-m["MemAvailable"]/m["MemTotal"])

def foreign_sim():
    names={"vcs","vcs1","vlogan","simv","xvlog","xelab","xsim","xsimk","vsim","verilator","vvp"}
    for p in Path("/proc").glob("[0-9]*/comm"):
        try:
            if p.read_text().strip() in names: return True
        except FileNotFoundError: pass
    return False

@contextlib.contextmanager
def lock(p):
    import fcntl
    with p.open("a") as f:
        fcntl.flock(f,fcntl.LOCK_EX)
        yield

def execute(argv,cwd,log):
    with log.open("w") as out:
        p=subprocess.Popen(argv,cwd=cwd,stdout=out,stderr=subprocess.STDOUT)
        return p.wait()

def job(a,out,case,extras):
    top,src,params,k=target(a.m,a.t,a.arm,a.legacy,case)
    vcs=shutil.which("vcs")
    if not vcs: raise SystemExit("vcs missing; initialize the licensed VCS environment")
    version=subprocess.check_output([vcs,"-ID"],stderr=subprocess.STDOUT,text=True)
    opts=["-full64","-sverilog","-timescale=1ns/1ps","-top",top]
    opts += [f"-pvalue+{top}.{key}={v}" for key,v in params.items()]
    dpi=case=="31"
    if dpi:
        # Linux-built real runtime driver; never run case 31 against a fake host.
        lib=Path(os.environ[f"LPU_P0_DPI{8*a.t}"]).resolve(strict=True)
        fixture=Path(os.environ[f"LPU_P0_IMAGE{8*a.t}"]).resolve(strict=True)
        opts+=["+define+FTLPU_P0_DPI","-LDFLAGS",f"-Wl,-rpath,{lib.parent} -Wl,--no-as-needed {lib} -Wl,--as-needed"]
        shutil.copyfile(fixture,out/"a.ftlpu")
    if a.fsdb:
        home=Path(os.environ["VERDI_HOME"])/"share/PLI/VCS/LINUX64"
        opts+=["+define+MIU_FSDB","-debug_access+all","-P",str(home/"novas.tab"),str(home/"pli.a")]
    h=hashlib.sha256(json.dumps([vcs,version,opts,os.environ.get("VCS_HOME"),os.environ.get("VERDI_HOME")]).encode())
    if dpi:h.update(hashlib.sha256(lib.read_bytes()).digest())
    for p in src:
        h.update(str(p.relative_to(ROOT)).encode()+b"\0");h.update(hashlib.sha256(p.read_bytes()).digest())
    # Hash local includes too, even if several tops share the same header tree.
    for p in sorted((ROOT/"rtl").rglob("*.svh")): h.update(hashlib.sha256(p.read_bytes()).digest())
    if a.fsdb:
        for p in (home/"novas.tab",home/"pli.a"):h.update(hashlib.sha256(p.read_bytes()).digest())
    cache=a.scratch/"cache"/h.hexdigest();cache.mkdir(parents=True,exist_ok=True)
    simv=cache/"simv"
    with lock(cache/"build.lock"):
        if not (simv.is_file() and (cache/"complete").is_file()):
            cmd=[vcs,*opts,"-Mdir="+str(cache/"csrc"),"-o",str(simv),*[str(p) for p in src]]
            (out/"compile.json").write_text(json.dumps(cmd,indent=2))
            if execute(cmd,cache,out/"compile.log"):raise SystemExit("VCS compile failed: "+str(out))
            (cache/"complete").touch()
    argv=[str(simv),"+CASE="+k,*extras]
    data=ROOT/"sim/miu/fixtures"
    if case in {"compiled160","disabled160"}:
        shutil.copyfile(data/"mem160.hex",out/"mem160.hex");argv+=["+COMPILED160"]
        if case=="disabled160":argv+=["+DISABLED"]
    if case=="unified_vxm_fp16":
        for f in ("queues.hex","input.hex","fp_golden.hex"):shutil.copyfile(data/f,out/f)
    if case in PEER:
        for f in (("a.hex","a.queues","b.hex","b.queues") if int(case)>=50 else ("imem.hex","queues.txt")):
            shutil.copyfile(ROOT/"sim/peer_c2c/fixtures"/f,out/f)
    if a.legacy and case not in PROG and not any(x.startswith("+GOLD=") for x in extras):
        # Same unused common TB initialization as run_product_p0.py; P0 cases
        # below use their own assertions, never use this for projection tests.
        gold=out/"p0_init.hex";gold.write_text("00\n"*(42*a.t*8));argv+=["+GOLD="+str(gold)]
    if a.fsdb:argv+=["+FSDB="+str(out/"window.fsdb"),f"+FROM={a.fsdb[0]}",f"+UNTIL={a.fsdb[1]}"]
    (out/"run.json").write_text(json.dumps(dict(command=argv,cache=str(cache),vcs=version),indent=2))
    rc=execute(argv,out,out/"run.log");log=(out/"run.log").read_text(errors="replace")
    wanted=("PASS " if case in PROG else ("T5 GUARDED" if case in {"54","55"} else "T5 PASS")
            if top=="peer_pair_system_tb" else "PASS shared DMA") if a.legacy else "PASS scope=DMA_boundary case="+case+" "
    if top=="miu_weight_parallel_tb":wanted="PASS weight case="+case+" "
    if (rc or wanted not in log or (case in P0 and P0[case] not in log) or
        (a.legacy and case not in PROG and f"case={k} " not in log)):
        raise SystemExit("FAIL or missing mandatory PASS marker: "+str(out))
    if case=="30":
        # Frozen numerical geometry oracle from the historical mixed16/32 P0 lock.
        bounds={2:"rows=1024 columns=52 rowbits=10 P=112 RT=128 Q=832 mem_imem=320 mxm_imem=16384",
                4:"rows=8192 columns=52 rowbits=13 P=192 RT=128 Q=384 mem_imem=3136 mxm_imem=8192"}
        if bounds[a.t] not in log:raise SystemExit("P0 product geometry differs from original lock: "+str(out))
    if case in PEER:
        matches=[s for s in log.splitlines() if s.startswith(wanted+f" V={8*a.t} ") and f"case={k} " in s]
        if len(matches)!=1:raise SystemExit("missing or duplicate physical Peer completion: "+str(out))
    (out/"result.json").write_text(json.dumps(dict(case=case,top=top,parameters=params,
        passed=True,metrics=[s for s in log.splitlines() if s.startswith(("W2_","W4_MIX","COLD_LOAD","I_WINDOW","STRIPE","HOL","PASS ","QOS_","PREFILL_"))]),indent=2))
    if os.getenv("LPU_MIU_CASE_RESULT"):
        Path(os.environ["LPU_MIU_CASE_RESULT"]).write_text(str(out/"result.json"))
    print(next(s for s in log.splitlines() if wanted in s),out,flush=True)

def main():
    p=argparse.ArgumentParser(__doc__)
    p.add_argument("--m",type=int,choices=[4,6,8],default=6);p.add_argument("--t",type=int,choices=[2,4],default=4)
    p.add_argument("--arm",type=int,choices=[0,1],default=0)
    group=p.add_mutually_exclusive_group(required=True)
    group.add_argument("--cases");group.add_argument("--acceptance",action="store_true")
    p.add_argument("--rtl-only",action="store_true",help="full matrix except the separately linked runtime/DPI case 31; report it NOT_RUN")
    p.add_argument("--legacy",action="store_true");p.add_argument("--plan",action="store_true")
    p.add_argument("--fsdb",type=int,nargs=2);p.add_argument("--scratch",type=Path)
    p.add_argument("--worker",type=Path,help=argparse.SUPPRESS)
    a,extra=p.parse_known_args()
    if extra and extra[0]=="--":extra=extra[1:]
    if any(not x.startswith("+") or x.startswith(("+CASE=","+FSDB=","+FROM=","+UNTIL=")) for x in extra):
        p.error("extra arguments must be non-reserved runtime +plusargs")
    if a.acceptance:
        if a.worker or a.legacy or a.fsdb or extra:p.error("full acceptance takes only --scratch or --plan")
        runs=[(m,t,arm,old,[c for c in cases if not (a.rtl_only and old and c=="31")])
              for m,t,arm,old,cases in matrix()]
        configs={(target(m,t,arm,old,c)[0],tuple(target(m,t,arm,old,c)[2].items()),c=="31")
                 for m,t,arm,old,cases in runs for c in cases}
        print(f"Acceptance: {sum(len(cases) for *_,cases in runs)} cases; {len(configs)} distinct non-debug builds",flush=True)
        if not a.plan:
            if platform.system()!="Linux" or "microsoft" in platform.release().lower():p.error("requires native Linux")
            if not a.scratch or ROOT in (a.scratch.resolve(),*a.scratch.resolve().parents):p.error("requires external scratch")
            for v in (() if a.rtl_only else (16,32)):
                for key in (f"LPU_P0_DPI{v}",f"LPU_P0_IMAGE{v}"):
                    if not Path(os.environ.get(key,"")).is_file():p.error("missing real legacy case 31 input: "+key)
            a.scratch=a.scratch.resolve();a.scratch.mkdir(parents=True,exist_ok=True)
            report=Path(tempfile.mkdtemp(prefix="matrix-",dir=a.scratch))
            results={};print("Acceptance report:",report,flush=True)
        for m,t,arm,old,cases in runs:
            cmd=[sys.executable,"-B",__file__,"--m",str(m),"--t",str(t),"--arm",str(arm)]
            if old:cmd.append("--legacy")
            if a.plan:
                subprocess.run(cmd+["--plan","--cases",",".join(cases)],check=True)
                continue
            for case in cases:
                key=f"M{m}_T{t}_ARM{arm}_{case}";ref=report/(key+".path")
                rc=subprocess.run(cmd+["--scratch",str(a.scratch),"--cases",case],
                                  env=dict(os.environ,LPU_MIU_CASE_RESULT=str(ref))).returncode
                results[key]={"status":"PASS" if rc==0 and ref.is_file() else "FAIL",
                              "result":ref.read_text() if ref.is_file() else None}
                (report/"results.json").write_text(json.dumps(results,indent=2))
        if a.rtl_only:
            print("NOT_RUN: legacy case 31 LPU16 and LPU32 (requires real runtime DPI and image)")
            if not a.plan:
                for t in (2,4):results[f"M6_T{t}_ARM0_31"]={"status":"NOT_RUN","reason":"--rtl-only"}
                (report/"results.json").write_text(json.dumps(results,indent=2))
        if not a.plan and any(r["status"]=="FAIL" for r in results.values()):raise SystemExit(1)
        return
    if a.rtl_only:p.error("--rtl-only is a modifier of --acceptance")
    cases=a.cases.split(",")
    if set(cases)-(set(P0)|PEER|set(PROG) if a.legacy else set(CASES)):p.error("unsupported case")
    if a.fsdb and (a.legacy or not 0<=a.fsdb[0]<a.fsdb[1]):p.error("invalid FSDB window")
    if a.plan:
        for c in cases:
            top,src,params,k=target(a.m,a.t,a.arm,a.legacy,c)
            print(f"{c}: {top} {params}, {len(src)} sources, +CASE={k}, no simulator launched")
        return
    if platform.system()!="Linux" or "microsoft" in platform.release().lower():
        p.error("native licensed Linux host required; WSL needs a Windows-aware shared admission broker")
    if not a.scratch:p.error("pass --scratch outside the product tree")
    a.scratch=a.scratch.resolve()
    if a.scratch==ROOT or ROOT in a.scratch.parents:p.error("scratch inside product tree")
    a.scratch.mkdir(parents=True,exist_ok=True)
    if a.worker:
        if os.getenv("LPU_MIU_GUARDED")!=str(os.getppid()):p.error("worker requires supervising parent")
        for c in cases:
            out=Path(tempfile.mkdtemp(prefix=c+"-",dir=a.worker));job(a,out,c,extra)
        return
    # Serialize on this machine, also across checkouts and scratch locations.
    # Do not start if a foreign simulator is visible. No signalling by name.
    with lock(Path("/var/tmp/ftlpu-simulation-v1.lock")):
        good=0
        while True:
            cpu,mem=sample();good=good+1 if cpu<=75 and mem<=80 and not foreign_sim() else 0
            if good<5:continue
            run=Path(tempfile.mkdtemp(prefix="run-",dir=a.scratch))
            env=dict(os.environ,LPU_MIU_GUARDED=str(os.getpid()))
            # Launch one case per admission; retries always receive new run directories.
            case=cases[0];args=[sys.executable,"-B",__file__,"--cases",case,"--scratch",str(a.scratch),
                "--m",str(a.m),"--t",str(a.t),"--arm",str(a.arm),"--worker",str(run)]
            if a.legacy:args.append("--legacy")
            if a.fsdb:args+=["--fsdb",*map(str,a.fsdb)]
            child=subprocess.Popen(args+extra,env=env,start_new_session=True)
            overload=False
            try:
                with (run/"admission.jsonl").open("w") as f:
                    for _ in range(5):
                        cpu,mem=sample();print(json.dumps(dict(cpu=cpu,memory=mem)),file=f,flush=True)
                        if child.poll() is None and (cpu>75 or mem>80):
                            overload=True;break
                if overload:
                    os.killpg(child.pid,signal.SIGKILL);child.wait();time.sleep(30);good=0;continue
                try: rc=child.wait(timeout=10800)
                except subprocess.TimeoutExpired:raise SystemExit("three-hour per-case timeout: "+str(run))
                if rc:raise SystemExit("failed: "+str(run))
            finally:
                if child.poll() is None:os.killpg(child.pid,signal.SIGKILL);child.wait()
            cases.pop(0);good=0
            if not cases:return

if __name__=="__main__":main()
