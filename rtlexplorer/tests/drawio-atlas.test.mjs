import test from 'node:test'
import { inflateSync } from 'node:zlib'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const dir = new URL('../docs/connection-atlas/', import.meta.url)
const read = (name) => readFileSync(new URL(name,dir))
const {pages,sources}=JSON.parse(read('manifest.json'))
test('every sheet has real draw.io cells, an embedded-XML PNG, and valid link rectangles',()=>{
  const xml=read('lpu-atlas.drawio').toString()
  const keys=new Set(pages.map(p=>p.key))
  assert.equal(keys.size,pages.length)
  assert.equal((xml.match(/<diagram /g)??[]).length,keys.size)
  for(const p of pages){
    assert.ok(xml.includes('<diagram id="'+p.key+'"'))
    const png=read(p.key+'.png')
    assert.equal(png.subarray(1,4).toString(),'PNG')
    let embedded=''
    for(let i=8;i<png.length;){const n=png.readUInt32BE(i);const tag=png.toString('ascii',i+4,i+8);const data=png.subarray(i+8,i+8+n)
      if(tag==='zTXt'&&data.toString('ascii',0,12)==='mxGraphModel')embedded=decodeURIComponent(inflateSync(data.subarray(data.indexOf(0)+2)).toString())
      i+=12+n
    }
    assert.ok(embedded.includes('<diagram id="'+p.key+'"')&&embedded.includes('<mxCell'),p.title+' missing embedded diagram')
    for(const a of p.links){
      assert.ok(keys.has(a.to));assert.ok(a.x>=0&&a.y>=0&&a.x+a.w<=p.width&&a.y+a.h<=p.height)
    }
  }
  assert.match(sources['rtl/lpu_top.sv'],/^[0-9a-f]{64}$/)
})
test('legacy sidebar units and both kinds of DMA each have a connection sheet',()=>{
  for(const k of ['ddr','axi','idma','load','qctl','west-mem','west-mxm','west-sxm','vxm','east-mem','east-sxm','east-mxm','data','transport','peer','weights','cluster','epoch']){
    assert.ok(pages.some(p=>p.key===k),k)
  }
})
test('each direct child port appears once, including the shared AXI wildcard',()=>{
  const pairs=new Set(),inst=new Set()
  const lines=read('top-bindings.tsv').toString().trimEnd().split(/\r?\n/).slice(1)
  for(const line of lines){const [i,,p,d,e,b]=line.split('\t');assert.ok(!pairs.has(i+'.'+p));pairs.add(i+'.'+p);inst.add(i)
    assert.ok(['input','output','inout'].includes(d))
    if(b==='implicit .*'){assert.equal(e,p);assert.equal(i,'u_shared')}
  }
  assert.deepEqual([...inst].sort(), ['u_weight_schedule','u_transport_context_admission','u_transport_wave_arbiter','u_transport_native_router',
    'u_transport_control','u_peer_subsystem','u_data','u_expert','u_shared','u_epoch','u_program_axi_read','u_program_control',
    'u_execution_control','u_half','u_qctl_fabric','u_compat_frontend','u_vxm_subsystem','u_stream_bridge'].sort())
  for(const p of ['m_axi_wvalid_o','m_axi_awaddr_o','m_axi_bvalid_i','m_axi_araddr_o','m_axi_rdata_i'])assert.ok(pairs.has('u_shared.'+p))
})

test('top keeps host movers above the cluster and all seven FU lanes drillable in physical order',()=>{
  const {links}=pages.find(p=>p.key==='top')
  const cluster=links.find(a=>a.to==='cluster')
  assert.ok(cluster)
  for(const key of ['data','peer','weights','transport','epoch','load','axi']){
    assert.ok(links.some(a=>a.to===key && a.y+a.h<=cluster.y),key)
  }
  const lastRow=['west-mxm','west-sxm','west-mem','vxm','east-mem','east-sxm','east-mxm']
    .map(key=>links.filter(a=>a.to===key && a.y>cluster.y).sort((a,b)=>b.y-a.y)[0])
  assert.ok(lastRow.every(Boolean))
  assert.ok(lastRow.every((a,i)=>i===0 || lastRow[i-1].x+lastRow[i-1].w<a.x))
  assert.equal(new Set(lastRow.map(a=>a.y)).size,1)
})

test('each hemisphere has seven ordered program relays, disjoint MEM taps, and one SXM/MXM exit after R6',()=>{
  const top=read('lpu-atlas.drawio').toString().match(/<diagram id="top"[\s\S]*?<\/diagram>/)[0]
  const cells=[...top.matchAll(/<mxCell\b([^>]+)>/g)].map(m=>Object.fromEntries(
    [...m[1].matchAll(/(\w+)="([^"]*)"/g)].map(a=>[a[1],a[2]])))
  const named=cells.map(c=>({...c,label:(c.value??'').replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('<br>','|').replace(/<[^>]*>/g,'')}))
  const edges=cells.filter(c=>c.edge==='1')
  const connected=(a,b)=>edges.some(e=>e.source===a.id&&e.target===b.id)
  const first=named.filter(c=>c.label==='R0|G0–1')
  assert.equal(first.length,2)
  assert.equal(new Set(first.map(c=>c.parent)).size,2)
  const exits=new Set()
  for(const start of first){
    const inChain=named.filter(c=>c.parent===start.parent)
    let prev
    for(let i=0;i<7;i++){
      const g=2*i, s=i*8, b=i*16
      const stage=inChain.find(c=>c.label==='R'+i+'|G'+g+(i===6?'':'–'+(g+1)))
      const tap=inChain.find(c=>c.label==='S'+s+'–'+Math.min(s+7,51)+'|B'+b+'–'+Math.min(b+15,103))
      assert.ok(stage&&tap&&connected(stage,tap),'missing local tap R'+i)
      if(prev)assert.ok(connected(prev,stage),'broken chain at R'+i)
      const tails=named.filter(c=>c.label.includes('链尾译码')&&connected(stage,c))
      assert.equal(tails.length,i===6?1:0)
      if(tails[0])exits.add(tails[0].id)
      prev=stage
    }
  }
  assert.equal(exits.size,2)
})



