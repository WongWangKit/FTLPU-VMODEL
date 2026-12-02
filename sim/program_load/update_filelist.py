"""Export the reviewed product manifest; do not glob alternate ICU implementations."""
from pathlib import Path
import re
ROOT = Path(__file__).resolve().parents[2]
manifest = (ROOT / 'rtl/filelist_product.f').read_text(encoding='utf-8').splitlines()
names = {}
for rel in manifest:
    path = ROOT / rel
    text = re.sub(r'/\*.*?\*/|//[^\n]*', '', path.read_text(encoding='utf-8-sig'), flags=re.S)
    for kind, name in re.findall(r'^\s*(module|package)\s+(\w+)', text, re.M):
        if name in names:
            raise ValueError(f'duplicate declaration: {name}: {names[name]}, {rel}')
        names[name] = rel
if names.get('lpu_top') != 'rtl/lpu_top.sv' or len(manifest) != len(set(manifest)):
    raise ValueError('invalid product top or repeated source')
for name in ('sim/filelist_program_integrated.f','sim/filelist.f'):
    (ROOT/name).write_text('\n'.join(manifest)+'\n',encoding='utf-8',newline='\n')
print(f'{len(manifest)} product source files; {len(names)} distinct declarations')
