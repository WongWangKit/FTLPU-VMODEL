"""Static, ordered product binding; optional TB. No work library or simulation."""
import argparse,hashlib,json,re,sys
from pathlib import Path
import pyslang as sl
p=argparse.ArgumentParser()
p.add_argument('--tb',type=Path)
p.add_argument('--out',type=Path)
p.add_argument('--list',type=Path,default=Path('rtl/filelist_product.f'))
a=p.parse_args()
paths=[Path(s.strip()) for s in a.list.read_text().splitlines() if s.strip() and not s.startswith(('#','//'))]
if a.tb:paths.append(a.tb)
assert len(set(paths))==len(paths)
opts=sl.ast.CompilationOptions()
top=a.tb.stem if a.tb else 'lpu_top'
if a.tb or a.list.name=='filelist_product.f':opts.topModules={top}
comp=sl.ast.Compilation(sl.Bag([opts]))
tree=sl.syntax.SyntaxTree.fromFiles(list(map(str,paths)))
comp.addSyntaxTree(tree)
diag=comp.getAllDiagnostics()
err=[e for e in diag if e.isError() and 'MissingTimeScale' not in str(e.code)]
for e in err[:24]:print(e.code,comp.sourceManager.getLineNumber(e.location),comp.sourceManager.getFileName(e.location))
log=sl.DiagnosticEngine.reportAll(comp.sourceManager,err)
print(sl.__version__,a.list,len(paths),'errors',len(err),'diagnostics',len(diag))
if log:print(log[:4000])
if a.out:
    a.out.write_text(json.dumps(dict(version=sl.__version__,top=list(opts.topModules),errors=len(err),diagnostics=len(diag),exclude='MissingTimeScale (xsim 1ns/1ps)',log=log,sources={str(f):hashlib.sha256(f.read_bytes()).hexdigest() for f in paths}),indent=2))
sys.exit(int(bool(err)))
