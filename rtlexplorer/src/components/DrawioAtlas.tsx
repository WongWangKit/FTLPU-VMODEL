import { useEffect, useRef, useState, type ReactNode } from 'react'
import type { Viewport } from '@xyflow/react'
import { atlasBase, referenceBase } from '../edition'
import AtlasVectorCanvas, {type Sheet} from './AtlasVectorCanvas'
import './drawio-atlas.css'

type Atlas={pages:Sheet[];sources:Record<string,string>}

export const atlasBlocks: Record<string,string> = {ddr:'physical:external:instruction-ddr', axi:'physical:external:program-bus',
  load:'physical:control:program-load',idma:'physical:control:instruction-dma',qctl:'physical:control:qctl',vxm:'physical:central:vxm'}
for (const h of ['west','east']) for (const fu of ['mxm','mem','sxm']) atlasBlocks[h+'-'+fu]='physical:'+h+':'+fu
export const isFuPage=(key:string)=>key==='vxm'||/^(west|east)-(mxm|sxm|mem)$/.test(key)

// Archives do not borrow a different edition's hierarchy or FU evidence.
export function ReferenceAtlas() {
  const [key,setKey]=useState(location.hash.slice(1)||'top'),views=useRef(new Map<string,Viewport>())
  useEffect(()=>{const refresh=()=>setKey(location.hash.slice(1)||'top');window.addEventListener('hashchange',refresh);return()=>window.removeEventListener('hashchange',refresh)},[])
  return <div style={{height:'100dvh'}}><DrawioAtlas historical pageKey={key} views={views.current} onPage={k=>{location.hash=k}} onLocate={()=>{}} onInteractive={()=>{}}/></div>
}

export default function DrawioAtlas({historical=false,pageKey,onPage,onLocate,onInteractive,views,children}:{
  historical?:boolean;pageKey:string;onPage:(key:string)=>void;onLocate:(module:string)=>void;onInteractive:()=>void;views:Map<string,Viewport>;children?:ReactNode
}){
  const base=historical?referenceBase:atlasBase
  const [data,setData]=useState<{atlas:Atlas;xml:XMLDocument}|null>(null),[error,setError]=useState(''),[search,setSearch]=useState('')
  const [sidebar,setSidebar]=useState(true),stage=useRef<HTMLElement>(null)
  useEffect(()=>{const a=new AbortController();const get=async(name:string)=>{const r=await fetch(base+name,{signal:a.signal,cache:'no-store'});if(!r.ok)throw Error();return r}
    Promise.all([get('manifest.json').then(r=>r.json()),get('lpu-atlas.drawio').then(r=>r.text())]).then(([atlas,content])=>{
      const xml=new DOMParser().parseFromString(content,'application/xml')
      if(!Array.isArray(atlas.pages)||!atlas.sources||xml.documentElement.tagName!=='mxfile')throw Error()
      setData({atlas,xml})
    }).catch(()=>{if(!a.signal.aborted)setError('无法载入本地矢量图册，请重新构建 Explorer。')});return ()=>a.abort()
  },[base])
  const atlas=data?.atlas,page=atlas?.pages.find(p=>p.key===pageKey),cluster=!historical&&pageKey==='cluster'

  const filtered=atlas?.pages.filter(p=>[p.title,p.key,p.group,...p.scope].join(' ').toLowerCase().includes(search.trim().toLowerCase()))??[]
  const name=(p:Sheet)=>!historical&&p.key==='cluster'?'FU 集群 · 前端与执行阵列':p.title
  return <main className={'rtl-atlas'+(sidebar?'':' atlas-wide')}>
    {sidebar&&<aside aria-label="架构导航"><header><small>RTL EXPLORER</small><h2>架构导航</h2></header>
    <input type="search" value={search} onChange={e=>setSearch(e.target.value)} placeholder="查找 FU、接口或模块" aria-label="搜索连接图"/>
    <div className="atlas-list">{[...new Set(filtered.map(p=>p.group))].map(g=><section key={g}><h3>{g}</h3>{filtered.filter(p=>p.group===g).map(p=><button key={p.key} className={p.key===pageKey?'current':''} aria-current={p.key===pageKey?'page':undefined} onClick={()=>onPage(p.key)}>{name(p)}<small>{isFuPage(p.key)||p.key==='cluster'?' ↳':''}</small></button>)}</section>)}{atlas&&!filtered.length&&<p>没有匹配的模块</p>}</div></aside>}
    <section className="atlas-stage" ref={stage}><div className="atlas-tools">
      <button aria-label="切换目录" onClick={()=>setSidebar(v=>!v)}>☰</button><button onClick={()=>onPage('top')}>lpu_top</button><span> / </span><strong>{page?name(page):'架构画布'}</strong>
      <button onClick={()=>{if(document.fullscreenElement)void document.exitFullscreen();else void stage.current?.requestFullscreen()}}>全屏</button>
      {!cluster&&!historical&&<button onClick={onInteractive}>交互检查器</button>}
      {historical&&<strong>历史矢量图 · 非当前 RTL</strong>}
      <details><summary>导出</summary><div><a href={base+'lpu-atlas.drawio'} download>Draw.io 源文件</a><a href={base+'top-bindings.tsv'} download>顶层接线表</a>{page&&<a href={base+page.key+'.png'} download>静态参考 PNG</a>}</div></details>
    </div>
    {cluster?<div className="atlas-live">{children}</div>:error||!page||!data?<div className="atlas-message">{error||(!atlas?'载入矢量拓扑…':'无此图页。')}</div>:
      <div className="atlas-live"><AtlasVectorCanvas key={page.key} xml={data.xml} page={page} onOpen={onPage} views={views} viewKey={base+page.key}/></div>}
    <footer><strong>{cluster?'FU 交互层':'矢量拓扑'}</strong>滚轮缩放 · 拖动平移 · 点击模块下钻 {historical?<a href="/">返回默认图册</a>:<span>冻结快照实例</span>}{!historical&&page?.scope.map(m=><button key={m} onClick={()=>onLocate(m)}>{m}</button>)}</footer></section></main>
}

