import { memo, useMemo, useRef, useState } from 'react'
import { Background, Panel, ReactFlow, ReactFlowProvider, ViewportPortal, useReactFlow, type Viewport } from '@xyflow/react'

export type Sheet = {key:string; title:string; group:string; scope:string[]; width:number; height:number;
  links:{x:number;y:number;w:number;h:number;to:string}[]}
type Line = {text:string; size:number; color:string; bold:boolean}
type Cell = {id:string; x:number;y:number;w:number;h:number; style:Record<string,string>; lines:Line[];to?:string;hitH?:number}
type Wire = {id:string; from:string;to:string; d:string; back:boolean; double:boolean}
const color=(v:string|undefined,otherwise:string)=>v==='none'||/^#[\da-f]{3,8}$/i.test(v??'')?v:otherwise
// Read only the plain text and paint attributes used by our local diagram writer.
// Never mount HTML, event attributes, external URLs, or other draw.io content.
function geometry(xml:XMLDocument,page:Sheet) {
  const root=Array.from(xml.getElementsByTagName('diagram')).find(d=>d.id===page.key)
  if(!root)throw Error('缺少矢量图：'+page.key)
  const vertices=new Map<string,Cell>(), wires:Wire[]=[]
  const cells=Array.from(root.getElementsByTagName('mxCell'))
  const style=(c:Element):Record<string,string>=>Object.fromEntries((c.getAttribute('style')??'').split(';').filter(Boolean).map(token=>{const [k,v='1']=token.split('=');return [k,v]}))
  for(const c of cells.filter(c=>c.hasAttribute('vertex'))){
    const g=c.firstElementChild!, s=style(c), parent=vertices.get(c.getAttribute('parent')??'')
    const x=Number(g.getAttribute('x'))+(parent?.x??0), y=Number(g.getAttribute('y'))+(parent?.y??0), w=Number(g.getAttribute('width')),h=Number(g.getAttribute('height'))
    const template=document.createElement('template');template.innerHTML=c.getAttribute('value')??''
    const lines=Array.from(template.content.querySelectorAll('font')).map(f=>({text:f.textContent??'',size:parseFloat(f.style.fontSize)||14,color:color(f.color,'#243a50')!,bold:!!f.querySelector('b')}))
    const hit=page.links.find(l=>Math.abs(l.x-x)<.01&&Math.abs(l.y-y)<.01&&Math.abs(l.w-w)<.01&&l.h<=h+.01)
    vertices.set(c.id,{id:c.id,x,y,w,h,style:s,lines,to:hit?.to,hitH:hit?.h})
  }
  for(const c of cells.filter(c=>c.hasAttribute('edge'))){
    const from=c.getAttribute('source')!,to=c.getAttribute('target')!,a=vertices.get(from),b=vertices.get(to),s=style(c)
    if(!a||!b)continue
    const pts=[[a.x+a.w*Number(s.exitX??.5),a.y+a.h*Number(s.exitY??.5)],...Array.from(c.querySelectorAll('Array > mxPoint')).map(q=>[Number(q.getAttribute('x')),Number(q.getAttribute('y'))]),[b.x+b.w*Number(s.entryX??.5),b.y+b.h*Number(s.entryY??.5)]]
    wires.push({id:c.id,from,to,d:'M'+pts.map(p=>p.join(',')).join(' L'),back:s.dashed==='1',double:s.startArrow==='block'})
  }
  const top=145,bottom=page.height-60
  return {vertices:[...vertices.values()].filter(c=>c.y>=top&&c.y+c.h<=bottom),wires,top,height:bottom-top}
}
type Props={xml:XMLDocument;page:Sheet;onOpen:(key:string)=>void;views:Map<string,Viewport>;viewKey:string}
function Canvas({xml,page,onOpen,views,viewKey}:Props){
  const model=useMemo(()=>geometry(xml,page),[xml,page]),flow=useReactFlow()
  const [zoom,setZoom]=useState(1),[hover,setHover]=useState<string|null>(null)
  const restore=useRef(views.get(viewKey)), ready=useRef(false)
  const fit=()=>flow.fitBounds({x:0,y:0,width:page.width,height:model.height},{padding:.025,duration:0})
  const related=new Set(model.wires.filter(w=>w.from===hover||w.to===hover).flatMap(w=>[w.from,w.to]))
  return <ReactFlow className="atlas-vector-flow" minZoom={.1} maxZoom={6} panOnDrag zoomOnScroll zoomOnPinch
    nodes={[]} edges={[]} nodesConnectable={false} proOptions={{hideAttribution:true}}
    onInit={async()=>{if(restore.current)await flow.setViewport(restore.current);else await fit();ready.current=true;setZoom(flow.getZoom())}}
    onMove={(_,v)=>{setZoom(v.zoom);if(ready.current)views.set(viewKey,v)}}>
    <Background gap={22} size={1} color="#c8d8df"/>
    <ViewportPortal><svg className="atlas-schematic" width={page.width} height={model.height} viewBox={`0 ${model.top} ${page.width} ${model.height}`} aria-label={page.title}>
      <defs>{[['data','#197b80'],['control','#78528c'],['lit','#bd6b15']].map(([k,c])=><marker key={k} id={'atlas-tip-'+k} markerWidth="6" markerHeight="6" refX="5.5" refY="3" orient="auto-start-reverse"><path d="M0 0 L6 3 L0 6 Z" fill={c}/></marker>)}</defs>
      {model.vertices.map(c=>{const s=c.style,active=c.id===hover,hilite=related.has(c.id),textOnly=s.text!==undefined||s.fillColor==='none'&&s.strokeColor==='none'
        const left=s.align==='left',upper=s.verticalAlign==='top',name=c.lines.map(l=>l.text).filter(Boolean).join(' · ')
        const clickProps=c.to?{role:'button',tabIndex:0,'aria-label':'打开：'+name,onClick:()=>onOpen(c.to!),onKeyDown:(e:React.KeyboardEvent)=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();onOpen(c.to!)}}}:{}
        return <g key={c.id} data-cell={c.id} className={c.to?'atlas-linked-cell':''}>
          <rect x={c.x} y={c.y} width={c.w} height={c.h} rx={s.ellipse!==undefined?c.w/2:2} fill={color(s.fillColor,'none')} stroke={active?'#00998b':hilite?'#bd6b15':color(s.strokeColor,'none')} strokeWidth={active||hilite?3:Number(s.strokeWidth??1)} strokeDasharray={s.dashed==='1'?'5 4':undefined}/>
          {!!c.lines.length&&<foreignObject x={c.x} y={c.y} width={c.w} height={c.h} pointerEvents="none"><div className="atlas-cell-label" style={{alignItems:left?'flex-start':s.align==='right'?'flex-end':'center',justifyContent:upper?'flex-start':'center',paddingLeft:Number(s.spacingLeft??0),paddingTop:Number(s.spacingTop??0),textAlign:left?'left':s.align==='right'?'right':'center'}}>{c.lines.map((l,i)=><span key={i} style={{fontSize:l.size,color:l.color,fontWeight:l.bold?700:400}}>{l.text}</span>)}</div></foreignObject>}
          {(c.to||!textOnly&&name)&&<rect {...clickProps} x={c.x} y={c.y} width={c.w} height={c.hitH??c.h} fill="transparent" onMouseEnter={()=>setHover(c.id)} onMouseLeave={()=>setHover(null)} onFocus={()=>setHover(c.id)} onBlur={()=>setHover(null)}><title>{name}{c.to?' · 点击进入':''}</title></rect>}
        </g>})}
      {model.wires.map(w=>{const lit=w.from===hover||w.to===hover,type=lit?'lit':w.back?'control':'data',tip='url(#atlas-tip-'+type+')'
        return <path key={w.id} d={w.d} pointerEvents="none" fill="none" stroke={lit?'#bd6b15':w.back?'#78528c':'#197b80'} strokeWidth={lit?3:1.8} strokeDasharray={w.back?'6 4':undefined} markerEnd={tip} markerStart={w.double?tip:undefined}/>})}
    </svg></ViewportPortal>
    <Panel position="bottom-left" className="atlas-lens"><button aria-label="缩小连接图" onClick={()=>flow.zoomOut()}>−</button><output>{Math.round(zoom*100)}%</output><button aria-label="放大连接图" onClick={()=>flow.zoomIn()}>＋</button><button onClick={fit}>适配</button><button title="显示原始尺寸" onClick={()=>flow.zoomTo(1)}>1:1</button></Panel>
  </ReactFlow>
}
export default memo(function AtlasVectorCanvas(props:Props){return <ReactFlowProvider><Canvas {...props}/></ReactFlowProvider>})

