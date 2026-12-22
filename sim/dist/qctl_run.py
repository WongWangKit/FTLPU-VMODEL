"""Run one independent QCTL case at a time using the global XSim admission queue."""
from pathlib import Path
import sys,subprocess as sp
root=Path(__file__).resolve().parents[2]
tools=root.parents[1]/'learn'/'vmodel_main_icu_merge_20261201'/'scripts'
out=Path(sys.argv[1]).resolve()
if Path('D:/LPU-scratch') not in out.parents:raise ValueError('choose an unused D:/LPU-scratch/... path')
out.mkdir(parents=True)
tests=['unified_qctl_phase_tb','program_qctl_tb','unified_qctl_bounds_tb','unified_qctl_packet_tb','program_eventslots_tb','qctl_dist_tb']
tests.append('qctl_csr_tb')
tests.append('qctl_transport_tb')
failed=[]
for name in sys.argv[2:] or tests:
    full=name in ('qctl_top_tb','qctl_write_tb')
    assert name in tests or full
    tb='sim/'+('dist' if name.startswith('qctl_') else 'program_load')+'/'+name+'.sv'
    manifest='sim/dist/qctl_csr.f' if name=='qctl_csr_tb' else 'sim/dist/qctl.f'
    if full:manifest='rtl/filelist_product.f'
    cmd=[sys.executable,'-B',tools/'v1_admit.py',out/name,sys.executable,'-B',tools/'v1_xsim.py',
         root,'WORK',manifest,tb,'--marker','PASS ']
    with (out/(name+'.txt')).open('w') as log:
        print(sp.list2cmdline(list(map(str,cmd))),file=log,flush=True)
        rc=sp.call(cmd,stdout=log,stderr=sp.STDOUT)
    if rc:failed.append(name)
if failed:sys.exit(','.join(failed))
