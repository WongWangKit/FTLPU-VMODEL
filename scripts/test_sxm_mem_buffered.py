"""Icarus regression for single-array transpose and cyclic barrel rotation."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--iverilog', default=shutil.which('iverilog') or 'C:/iverilog/bin/iverilog.exe')
    parser.add_argument('--vvp', default=shutil.which('vvp') or 'C:/iverilog/bin/vvp.exe')
    args = parser.parse_args()
    build = ROOT / 'build/sxm_mem_buffered'
    build.mkdir(parents=True, exist_ok=True)
    sxm = ['rtl/sxm/lpu_sxm_stream_boundary.sv', 'rtl/sxm/lpu_sxm_fifo_execution.sv']
    mem = ['rtl/mem_native/mem_bank_control_column.sv', 'rtl/mem_native/mem_bank_superlane_leaf.sv',
           'rtl/mem_native/mem_logical_bank_column.sv']
    cases = []
    for t in (2, 4, 8):
        cases += [
            ('sxm_mem_buffered_tb', t, sxm + ['sim/tb/sxm_mem_buffered_tb.sv']),
            ('sxm_mem_buffered_mem_tb', t, sxm + mem + ['sim/tb/sxm_mem_buffered_mem_tb.sv']),
            ('sxm_fifo_contract_tb', t, sxm + ['rtl/icu/icu_sxm/lpu_sxm_fifo_frontend.sv',
                                             'sim/program_load/sxm_fifo_contract_tb.sv']),
            ('mem_diag_contract_tb', t, mem + ['sim/program_load/mem_diag_contract_tb.sv']),
        ]
    cases += [('mem_diag_reject_tb', None, mem + ['rtl/mem_native/mem_slice.sv',
                                                'sim/program_load/mem_diag_reject_tb.sv'])]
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
            command += ['-o', target.relative_to(ROOT).as_posix()] + files
            # Windows Icarus needs a valid pipe handle for stdin under automation.
            compiled = subprocess.run(command, cwd=ROOT, stdin=subprocess.PIPE, capture_output=True, text=True, timeout=60)
            (build/(name+'_compile.log')).write_text(compiled.stdout+compiled.stderr, encoding='utf-8')
            if compiled.returncode:
                raise RuntimeError(f'{name} compile failed ({compiled.returncode}); {command}; see compile log')
            ran = subprocess.run([args.vvp, target.relative_to(ROOT).as_posix()], cwd=ROOT, stdin=subprocess.PIPE, capture_output=True, text=True, timeout=60)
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
