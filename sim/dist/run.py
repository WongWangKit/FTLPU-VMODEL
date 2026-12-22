"""Shared machine admission, single immutable snapshot per ordered configuration."""
import argparse,subprocess,sys
from pathlib import Path
repo=Path(__file__).resolve().parents[2]
tools=repo.parents[1]/'learn/vmodel_main_icu_merge_20261201/scripts'
p=argparse.ArgumentParser()
p.add_argument('out',type=Path)
p.add_argument('case',choices=['system','native','control','cells'])
p.add_argument('--tiles',type=int,choices=[2,4],default=4)
p.add_argument('--pair',action='store_true')
p.add_argument('--arm',action='store_true')
a=p.parse_args()
if (a.arm or a.pair) and a.case!='system':p.error('--arm/--pair require system')
out=a.out.resolve()
if not out.is_relative_to(Path("D:/LPU-scratch")) or out.exists():p.error("need a fresh scratch directory")
tb='dist_'+a.case+'_tb'
manifest='rtl/filelist_product.f' if a.case in ('system','cells') else 'sim/dist/'+a.case+'.f'
cmd=[sys.executable,'-B',tools/'v1_admit.py',out,sys.executable,'-B',tools/'v1_xsim.py',
     repo,'WORK',manifest,'sim/dist/'+tb+'.sv','--marker','^PASS DIST_'+a.case.upper()+' ']
if a.case!='control':cmd+=['--param','T='+str(a.tiles)]
if a.case=='system':cmd+=['--param','PAIR='+str(int(a.pair))]
if a.arm:cmd+=['--param','ARM=1']
sys.exit(subprocess.call(cmd,cwd=repo))
