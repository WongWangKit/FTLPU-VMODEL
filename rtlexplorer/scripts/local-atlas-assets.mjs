import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

// Public builds have no local config. A local build packages only explicitly injected editions.
export default function localAtlas() {
  const local = existsSync(new URL('../config.json',import.meta.url))
  const root = new URL('../artifacts/atlas-editions/',import.meta.url)
  const files = new Map()
  function edition(name) {
    const pointer = new URL(name+'.json',root)
    if (!local || !existsSync(pointer)) return ''
    const {id} = JSON.parse(readFileSync(pointer,'utf8'))
    if (!/^[a-f0-9]{20}$/.test(id)) throw Error('Invalid atlas edition')
    const dir = new URL(id+'/',root), base = '/local-atlas/'+id+'/'
    for (const n of readdirSync(fileURLToPath(dir))) files.set(base+n,new URL(n,dir))
    return base
  }
  const current=edition('current'), reference=edition('reference')
  return {name:'local-rtl-atlas',
    config:()=>({define:{__LOCAL_EXPLORER__:JSON.stringify(local),__ATLAS_BASE__:JSON.stringify(current),__REFERENCE_BASE__:JSON.stringify(reference)}}),
    generateBundle(){for(const [key,url] of files)this.emitFile({type:'asset',fileName:key.slice(1),source:readFileSync(url)})},
    configureServer(server){server.middlewares.use((req,res,next)=>{
      const url=files.get((req.url??'').split('?')[0]);if(!url)return next()
      res.setHeader('Content-Type',url.pathname.endsWith('.json')?'application/json':url.pathname.endsWith('.png')?'image/png':'application/octet-stream')
      res.end(readFileSync(url))
    })}
  }
}


