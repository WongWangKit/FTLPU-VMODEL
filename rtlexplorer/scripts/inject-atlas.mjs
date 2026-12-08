// Explicit local publication. Scanning and ordinary builds never change these editions.
import { promises as fs } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'

const root = fileURLToPath(new URL('../', import.meta.url))
const store = path.join(root,'artifacts','atlas-editions')
const archive = process.argv[2] === '--archive'
if (process.argv.length !== (archive ? 4 : 2)) throw Error('Usage: node scripts/inject-atlas.mjs [--archive <atlas-directory>]')
const source = archive ? path.resolve(process.argv[3]) : path.join(root,'docs','connection-atlas')
await fs.mkdir(store,{recursive:true})
const stage = await fs.mkdtemp(path.join(store,'stage-'))
try {
  const manifest = JSON.parse(await fs.readFile(path.join(source,'manifest.json'),'utf8'))
  const keys = manifest.pages.map(p=>p.key)
  if (!keys.includes('top') || new Set(keys).size!==keys.length || keys.some(k=>!/^[a-z0-9-]+$/.test(k))) throw Error('Invalid atlas page keys')
  const xml = await fs.readFile(path.join(source,'lpu-atlas.drawio'),'utf8')
  for (const p of manifest.pages) if (!xml.includes('<diagram id="'+p.key+'"') || p.links.some(l=>!keys.includes(l.to))) throw Error('Invalid atlas page or link: '+p.key)
  const names = ['manifest.json','lpu-atlas.drawio','top-bindings.tsv','bitmaps.zip',...keys.map(k=>k+'.png')]
  for (const n of names) await fs.copyFile(path.join(source,n),path.join(stage,n))
  if (!archive) {
    execFileSync(process.execPath,[path.join(root,'scripts','export-public-snapshot.mjs'),'--output',path.join(stage,'snapshot.json')],{stdio:'inherit'})
    const s = JSON.parse(await fs.readFile(path.join(stage,'snapshot.json'),'utf8'))
    if (s.summary.selectedTop !== 'lpu_top' || s.sourceFiles.length !== Object.keys(manifest.sources).length ||
        !s.sourceFiles.every(f=>manifest.sources[f.file] === f.sha256)) throw Error('图册与所选快照指纹不符；未切换发布版本。')
    names.push('snapshot.json')
  }
  const hash=createHash('sha256')
  for(const n of names.sort()) hash.update(n+'\0'+createHash('sha256').update(await fs.readFile(path.join(stage,n))).digest('hex'))
  const id=hash.digest('hex').slice(0,20), dest=path.join(store,id)
  try { await fs.rename(stage,dest) } catch(e) { if(!(await fs.stat(dest).catch(()=>null))?.isDirectory()) throw e }
  const pointer=path.join(store,archive?'reference.json':'current.json'), tmp=pointer+'.'+process.pid+'.tmp'
  await fs.writeFile(tmp,JSON.stringify({id})+'\n'); await fs.rename(tmp,pointer)
  console.log((archive?'历史图册':'默认图册')+' '+id+' · '+keys.length+' pages. Run pnpm build to serve it.')
} finally {
  if (path.dirname(path.resolve(stage)) !== path.resolve(store) || !path.basename(stage).startsWith('stage-')) throw Error('Unexpected staging directory')
  await fs.rm(stage,{force:true,recursive:true})
}
