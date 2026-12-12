"""Icarus regression for single-array transpose and cyclic barrel rotation."""
import argparse
import hashlib
import json
from pathlib import Path
import os
import sys
import time
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--iverilog', default=shutil.which('iverilog') or 'C:/iverilog/bin/iverilog.exe')
    parser.add_argument('--vvp', default=shutil.which('vvp') or 'C:/iverilog/bin/vvp.exe')
    parser.add_argument('--sim', choices=['auto','icarus','xsim'], default='auto')
    parser.add_argument('--out', type=Path)
    parser.add_argument('--case', help=argparse.SUPPRESS)
    args = parser.parse_args()
    build = args.out or Path('D:/LPU-scratch') / ('sxm_buffered_'+str(time.time_ns()))
    build.mkdir(parents=True, exist_ok=True)
    sxm = ['rtl/sxm/lpu_sxm_stream_boundary.sv', 'rtl/sxm/lpu_sxm_fifo_execution.sv']
    mem = ['rtl/core/lpu_pkg.sv', 'rtl/mem_native/mem_bank_control_column.sv', 'rtl/mem_native/mem_bank_superlane_leaf.sv',
           'rtl/mem_native/mem_logical_bank_column.sv']
    icu = ['rtl/common/lpu_sram.sv','rtl/common/lpu_fifo.sv','rtl/icu/lpu_program_prime_window.sv']
    icu += [p for p in (ROOT/'rtl/filelist_product.f').read_text().splitlines() if p.startswith('rtl/icu/icu_sxm/')]
    cases = []
    for t in (2, 4, 8):
        cases += [
            ('sxm_mem_buffered_tb', t, sxm + ['sim/tb/sxm_mem_buffered_tb.sv']),
            ('sxm_mem_buffered_mem_tb', t, sxm + mem + ['sim/tb/sxm_mem_buffered_mem_tb.sv']),
            ('sxm_fifo_contract_tb', t, sxm + icu + [
                                             'sim/program_load/sxm_fifo_contract_tb.sv']),
            ('mem_diag_contract_tb', t, mem + ['sim/program_load/mem_diag_contract_tb.sv']),
        ]
    cases += [('mem_diag_reject_tb', None, mem + ['rtl/mem_native/mem_slice.sv',
                                                'sim/program_load/mem_diag_reject_tb.sv'])]
    # The shared gate admits each compile/elaborate/run as a single machine job.
    sim = args.sim if args.sim != 'auto' else ('icarus' if Path(args.iverilog).is_file() else 'xsim')
    learn = ROOT.parents[1] / 'learn'
    gate = learn/'common/lpu_single_job.py'
    runner = learn/'vmodel_main_icu_merge_20261201/scripts/v1_xsim.py'
    if not args.case:
        results = {}
        for top,t,_ in cases:
            name=top+(f'_T{t}' if t else '')
            rc=subprocess.run([sys.executable,'-B',str(gate),str(build/name),sys.executable,'-B',__file__,
                '--out',str(build),'--sim',sim,'--case',name,'--iverilog',args.iverilog,'--vvp',args.vvp],cwd=ROOT).returncode
            results[name]=rc
            print(name, 'PASS' if rc==0 else 'FAIL',flush=True)
        (build/'matrix.json').write_text(json.dumps(results,indent=2))
        raise SystemExit(int(any(results.values())))
    cases=[c for c in cases if c[0]+(f'_T{c[1]}' if c[1] else '')==args.case]
    if len(cases)!=1 or 'LPU_ATTEMPT' not in os.environ:raise RuntimeError('case must run inside machine gate')
    build=Path(os.environ['LPU_ATTEMPT'])
    if sim=='xsim':
        top,t,files=cases[0]
        # Use the same unit dependency set as Icarus. Unrelated product-top
        # edits must not invalidate a transpose/diagonal SRAM unit snapshot.
        manifest=build/'sxm_unit.f'
        manifest.write_text(''.join(f+'\n' for f in files),encoding='ascii')
        raise SystemExit(subprocess.run([sys.executable,'-B',str(runner),str(ROOT),'WORK',str(manifest),
            files[-1],'--marker','^PASS ',*(['--param',f'T={t}'] if t else [])],cwd=ROOT).returncode)
    results = []
    sources = sorted({f for _, _, files in cases for f in files})
    report = {'sources_sha256': {f: hashlib.sha256((ROOT/f).read_bytes()).hexdigest() for f in sources},
              'cases': results}
    try:
        for top, t, files in cases:
            name = top + (f'_T{t}' if t else '')
            target = build / (name + '.vvp')
            command = [args.iverilog, '-g2012', '-s', top]
            if t:
                command += [f'-P{top}.T={t}']
            command += ['-o', target.as_posix()] + files
            # Windows Icarus needs a valid pipe handle for stdin under automation.
            compiled = subprocess.run(command, cwd=ROOT, stdin=subprocess.PIPE, capture_output=True, text=True, timeout=60)
            (build/(name+'_compile.log')).write_text(compiled.stdout+compiled.stderr, encoding='utf-8')
            if compiled.returncode:
                raise RuntimeError(f'{name} compile failed ({compiled.returncode}); {command}; see compile log')
            ran = subprocess.run([args.vvp, target.as_posix()], cwd=ROOT, stdin=subprocess.PIPE, capture_output=True, text=True, timeout=60)
            (build/(name+'_run.log')).write_text(ran.stdout+ran.stderr, encoding='utf-8')
            ok = ran.returncode == 0 and 'PASS ' in ran.stdout and 'FATAL' not in ran.stdout
            results.append({'name': name, 'passed': ok, 'command': command})
            print(ran.stdout, end='', flush=True)
            if not ok:
                raise RuntimeError(f'{name} simulation failed')
    finally:
        (build/'results.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
    print(f'PASS {len(results)} regression configurations')

if __name__ == '__main__':
    main()
