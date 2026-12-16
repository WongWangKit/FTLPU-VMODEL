"""File and identifier checks. No simulator, external work library or historical HDL."""
import json,re,sys
from pathlib import Path
root=Path(__file__).resolve().parents[2]
defs={}
files=set()
# Closed set from the baseline handoff. Historical snapshots are not inputs.
retired=set('''lpu_miu lpu_miu_csr lpu_miu_desc_fetch lpu_miu_dma_planes
lpu_miu_gearbox lpu_miu_load_contexts lpu_miu_native_port lpu_miu_peer_ring
lpu_miu_rx_pool lpu_miu_wave_bank lpu_miu_weight_ctrl lpu_miu_writer
lpu_program_load_controller lpu_program_distribute_elastic_stage lpu_program_distributor
lpu_qctl_event_buffer lpu_qctl_global_subsystem lpu_qctl_relay lpu_qctl_relay_chain
miu_qos_tb miu_system_tb miu_weight_parallel_tb bparallel_mixed_peer_tb'''.split())
refs=[]
for dirname in ('rtl','sim','scripts'):
    for p in sorted((root/dirname).rglob('*')):
        if not p.is_file():continue
        src=p.relative_to(root).as_posix()
        if p.suffix.lower() not in ('.sv','.svh','.vh','.v','.f','.tcl','.py','.ps1','.sh'):continue
        if p.resolve()==Path(__file__).resolve():continue
        files.add(src)
        text=p.read_text(encoding='utf-8-sig')
        if p.suffix in ('.sv','.svh','.vh','.v'):
            text=re.sub(r'"(?:\\.|[^"\\])*"|/\*[\s\S]*?\*/|//[^\n]*','',text)
            for name in re.findall(r'\b(?:module|package)\s+(?:(?:automatic|static)\s+)?([\w$]+)',text):
                if name in defs:raise ValueError((name,src,defs[name]))
                defs[name]=src
        for name in (set(re.findall(r'\b\w+\b',text)) & retired):
            refs.append((name,src))
if refs:sys.exit(str(refs))
print(json.dumps(dict(scanned=len(files),unique=len(defs),retired=sorted(retired),references=refs,definitions=defs),indent=2))
