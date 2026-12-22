"""Check historical assertions against their own Git RTL. Static only; no workspace overlays."""
from pathlib import Path
import argparse
import hashlib
import io
import json
import subprocess
import tarfile
import pyslang as sl

ROOT = Path(__file__).resolve().parents[2]
SETS = (
    ('cd891065618d9431a635337f82e872da3b9d3d7b', 'sim/filelist.f', 'sim/tb',
     'lpu_mem_stream lpu_mxm_accumulator lpu_mxm_block8 lpu_mxm_column lpu_mxm_int8_dequant '
     'lpu_mxm_vector lpu_smoke lpu_smollm2_ffn lpu_vxm_fp16 lpu_vxm_fp32_arithmetic lpu_vxm_int8'),
    ('ef00bda18403b7169b0a7ea2236f09b5f1fafc05', 'sim/filelist_program_integrated.f',
     'sim/program_load', 'program_system shared_dma_system peer_pair_system'),
)


def check():
    result = {}
    for sha, manifest, folder, tests in SETS:
        cmd = ['git', '-C', str(ROOT), 'archive', sha, 'rtl', manifest, folder]
        with tarfile.open(fileobj=io.BytesIO(subprocess.check_output(cmd))) as archive:
            def read(path):
                return archive.extractfile(path).read().decode('utf-8-sig').replace('\r\n', '\n')
            paths = [p.strip() for p in read(manifest).splitlines() if p.strip().startswith('rtl/')]
            assert len(paths)==len(set(paths)) and 'rtl/lpu_top.sv' in paths
            tree = sl.syntax.SyntaxTree.fromText('\n'.join(map(read,paths)))
            for test in tests.split():
                top = test+'_tb'
                path = f'{folder}/{top}.sv'
                source = read(path)
                kept = ROOT/'sim/legacy'/Path(path).relative_to('sim')
                if (ROOT/path).exists():
                    raise ValueError(f'legacy top in active tree: {path}')
                if kept.read_text(encoding='utf-8-sig') != source:
                    raise ValueError(f'archival assertions drifted: {kept}')
                opts=sl.ast.CompilationOptions()
                opts.topModules={top}
                comp=sl.ast.Compilation(sl.Bag([opts]))
                comp.addSyntaxTree(tree)
                if top=='peer_pair_system_tb':
                    comp.addSyntaxTree(sl.syntax.SyntaxTree.fromText(read('sim/program_load/shared_dma_system_tb.sv')))
                comp.addSyntaxTree(sl.syntax.SyntaxTree.fromText(source))
                errors=[d for d in comp.getAllDiagnostics() if d.isError() and 'MissingTimeScale' not in str(d.code)]
                result[top]=dict(revision=sha,manifest=manifest,rtl=len(paths),path=path,
                    hash=hashlib.sha256(source.encode()).hexdigest(),errors=len(errors),
                    first=sl.DiagnosticEngine.reportAll(comp.sourceManager,errors[:1])[:350])
                print(top,len(errors),result[top]['first'][:120])
                del comp
    return result


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--out',type=Path,required=True)
    args=p.parse_args()
    result=check()
    with args.out.open('x',encoding='utf8') as f:
        json.dump(result,f,indent=2)
    raise SystemExit(int(any(r['errors'] for r in result.values())))
