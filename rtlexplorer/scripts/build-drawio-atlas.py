"""Build the local Explorer's editable atlas from the reviewed paths and scanned filelist.
Run after rescan, then pnpm build. Pass --drawio PATH if Desktop is not on PATH."""
from pathlib import Path
from collections import Counter
import argparse, csv, hashlib, html, json, os, re, runpy, shutil, subprocess, tempfile, zipfile
import xml.etree.ElementTree as ET
from PIL import Image

APP=Path(__file__).resolve().parents[1]
OUT=APP/'docs'/'connection-atlas'
src=runpy.run_path(str(APP/'scripts'/'atlas-pages.py'))
pages=src['PAGES']
j=json.loads((APP/'data'/'architecture-snapshot.json').read_text('utf-8-sig'))
repo=Path(j['project']['projectRoot'])
mods={m['name']:m for m in j['modules']}
files={f['file']:f['sha256'] for f in j['sourceFiles']}
if j['summary']['selectedTop']!='lpu_top': raise ValueError('Scan lpu_top first')
for f,h in files.items():
    if hashlib.sha256((repo/f).read_bytes()).hexdigest()!=h: raise ValueError('Rescan modified RTL: '+f)
names='''u_program_control 程序控制 load
u_program_axi_read 程序读适配 axi
u_shared 共享 AXI axi
u_data 数据 DMA data
u_half 东西半球实例 cluster
u_execution_control 全局启动与退休 epoch
u_compat_frontend 中央兼容指令入口 vxm
u_stream_bridge 被动 VXM 边界 vxm
u_epoch 生命周期控制 epoch
u_expert 专家装载 weights
u_weight_schedule 权重调度 weights
u_transport_control 执行边界控制 transport
u_transport_context_admission 上下文准入 transport
u_transport_wave_arbiter 波次仲裁 transport
u_transport_native_router 原生访存路由 transport
u_peer_subsystem Peer 接口 peer
u_returns 读返回排序 axi
u_instruction_dma 指令 DMA idma
u_config_fifo 配置 FIFO -
u_outstanding_id_fifo 在途 ID FIFO -
u_response_fifo 响应 FIFO -
u_reassembler 指令字重组 load
u_word_fifo 指令字 FIFO -
u_loader 装载控制 -
u_distributor 东西分发 -
u_prime_fifo PRIME FIFO -
u_east_commit_fifo 东侧提交记账 FIFO -
u_west_commit_fifo 西侧提交记账 FIFO -
u_generation_events 事件缓冲 -
u_load_manager 分区装载 -
u_east_relay_chain 东侧中继 -
u_west_relay_chain 西侧中继 -
endpoint 队列端点 -
rx 读数据 FIFO -
tx 写数据 FIFO -
lengths Burst 长度 FIFO -
window_check 访问窗口检查 -
u_program 程序 Peer -
u_peer 主机 Peer -
u_relay 区域程序中继 -
u_issue_frontend 队列发射前端 -
u_calendar SXM 发射日历 -
u_qctl_fabric QCTL 网络 qctl
u_vxm_subsystem 中央 VXM vxm
u_mem_subsystem 区域 MEM -
u_sxm_fifo FIFO 转置与段旋转 -
u_frontend 本地前端 -
u_mem_wave DMA 波次 -
u_native_mem 原生存储与流接口 -
boundary 双向流边界 -
u_execution 执行核 -
u_core 矩阵计算核 -
u_result_return 部分和返回 -
u_backend 累加与结果输出 -
u_instruction_controller 顺序指令控制 -'''
N={s.split()[0]:tuple(s.split(' ',1)[1].rsplit(' ',1)) for s in names.splitlines()}
top={i['name'] for i in mods['lpu_top']['instances']}
assert top=={'u_vxm_subsystem','u_qctl_fabric','u_execution_control','u_compat_frontend','u_stream_bridge'} | {k for k in N if k in [src[t] for t in 'PC PA AX DA EX WS PE FU RT WA CT AD EP'.split()]}, 'Top changed: review paths first'
E=ET.SubElement
NAVY='#172B57'; TEAL='#176D70'; MUTED='#526982'; CTRL='#70528A'; BG='#F7F9FC'
def htmltext(s,sz,color=NAVY,bold=False):
    t=html.escape(s)
    return '<font face="Microsoft YaHei, Arial" color="'+color+'" style="font-size:'+str(sz)+'px">'+('<b>'+t+'</b>' if bold else t)+'</font>'
def model(w,h):
    m=ET.Element('mxGraphModel',adaptiveColors='none',page='1',pageWidth=str(w),pageHeight=str(h),background=BG,grid='0')
    r=E(m,'root'); E(r,'mxCell',id='0'); E(r,'mxCell',id='1',parent='0');return m,r
def v(r,x,y,w,h,value,style):
    i=str(len(r)); c=E(r,'mxCell',id=i,value=value,style=style,vertex='1',parent='1')
    E(c,'mxGeometry',x=str(x),y=str(y),width=str(w),height=str(h),**{'as':'geometry'}); return i
def label(r,x,y,w,h,t,size,color=NAVY,bold=False,align='left'):
    return v(r,x,y,w,h,htmltext(t,size,color,bold),'text;html=1;whiteSpace=wrap;strokeColor=none;fillColor=none;align='+align+';verticalAlign=middle;spacing=0;')
def rect(r,x,y,w,h,fill):
    return v(r,x,y,w,h,'','rounded=0;strokeColor=none;fillColor='+fill+';')
def edge(r,a,b,sa,ta,back=False,pts=()):
    i=str(len(r)); style='edgeStyle=none;rounded=0;endArrow=block;endFill=1;strokeWidth=2.1;strokeColor='+ (CTRL+';dashed=1;dashPattern=5 3' if back else TEAL)
    c=E(r,'mxCell',id=i,parent='1',edge='1',source=a,target=b,style=style+';exitX=%s;exitY=%s;entryX=%s;entryY=%s;exitPerimeter=0;entryPerimeter=0;'%(*sa,*ta))
    g=E(c,'mxGeometry',relative='1',**{'as':'geometry'})
    if pts:
        ar=E(g,'Array',**{'as':'points'})
        for x,y in pts:E(ar,'mxPoint',x=str(x),y=str(y))
def node(r,p,x,y,w,h,k):
    bound=k.startswith('@')
    if bound: title,sub=k[1:].split('|'); dest='ddr' if k==src['BUS'] else None
    else:
        title,dest=N[k];sub=k
        assert any(any(i['name']==k for i in mods[m]['instances']) for m in p['scope']) or k in top and 'lpu_top' in p['scope'],(p['key'],k)
    storage=any(t in title for t in ['FIFO','缓冲','存储'])
    fill= '#F0F2F7' if bound else '#F3EAD2' if storage else '#DEEEE5' if any(t in title for t in ['控制','准入','调度','仲裁','前端','检查']) else '#DBE8F7'
    desc=htmltext(title,21,NAVY,True)+'<br>'+htmltext(sub,13,MUTED)
    i=v(r,x,y,w,h,desc,'rounded=0;html=1;whiteSpace=wrap;strokeWidth=1.6;strokeColor='+('#8493A5;dashed=1' if bound else NAVY)+';fillColor='+fill+';align=center;verticalAlign=middle;')
    if dest and dest!='-' and dest!=p['key']:p['links'].append(dict(x=x,y=y,w=w,h=h,to=dest))
    return i
def make(p,no):
    if p['key']=='top':
        from atlas_top import SIZE,draw
        m,r=model(*SIZE)
        draw(r,p,v,edge,mods,j['project']['git']['head'])
        return m
    w=1420
    h=158+len(p['rows'])*140+76
    m,r=model(w,h);rect(r,0,0,w,h,BG);rect(r,0,0,w,9,TEAL)
    label(r,35,25,w-240,22,'LPU   /   RTL CONNECTION ATLAS     •     '+p['group'],14,TEAL,True)
    label(r,33,53,w-110,46,p['title'],33,NAVY,True)
    label(r,w-134,34,100,37,'%02d   /   %02d'%(no,len(pages)),17,MUTED,True,'right')
    label(r,35,104,w-66,37,p['note'],16,MUTED)
    p.update(width=w,height=h,links=[])
    for ix,(title,path) in enumerate(p['rows']):
        y=157+ix*140
        rect(r,27,y,w-54,128,'#FFFFFF')
        label(r,45,y+5,650,26,('%02d   '%(ix+1))+title,15,TEAL,True)
        keys=path[::2]; links=path[1::2];bw=224 if len(keys)>3 else 257
        x0=48; gap=(w-2*x0-len(keys)*bw)/(len(keys)-1)
        xx=[x0+i*(bw+gap) for i in range(len(keys))]
        ids=[node(r,p,x,y+40,bw,71,k) for x,k in zip(xx,keys)]
        for i,t in enumerate(links):
            f,*rev=t.split('/',1);a,b=ids[i:i+2];q=.37 if rev else .52
            edge(r,a,b,(1,q),(0,q))
            label(r,xx[i]+bw,y+36 if rev else y+40,gap,27,f,14,TEAL,True,'center')
            if rev:
                edge(r,b,a,(0,.69),(1,.69),True)
                label(r,xx[i]+bw,y+92,gap,26,rev[0],14,CTRL,True,'center')
    rect(r,34,h-56,w-68,1,'#BCCBD6')
    label(r,36,h-50,w-74,42,'实线  主通道     ·     紫色虚线  反向通道     ·     灰色虚框  端口或逻辑说明     ·     省略时钟、复位及反向 READY     |     RTL '+j['project']['git']['head'][:7],14,MUTED)
    return m
def serialize(path,root):
    xml=ET.tostring(root,encoding='unicode')
    # Repair pass from the vendored drawio skill (XML writer already escapes values).
    xml=re.sub(r'<mxCell id="([^"]+)" parent="\1"\s*/>',r'<mxCell id="\1" parent="0"/>',xml)
    ET.fromstring(xml); path.write_text(xml,encoding='utf8')
def directions(module):
    """Read the ANSI product module header, including inherited directions in a,b lists."""
    raw=(repo/module['file']).read_text('utf-8-sig')
    raw=re.sub(r'//[^\n]*|/\*[\s\S]*?\*/',' ',raw)
    header=raw.split('module '+module['name'],1)[1].split(';',1)[0]
    start=re.search(r'\b(input|output|inout)\b',header).start()
    header=header[start:].rstrip().removesuffix(')')
    result={};direction=None
    for term in re.split(r',(?![^\[\]]*\])',header):
        d=re.search(r'\b(input|output|inout)\b',term)
        if d:direction=d[1]
        term=re.sub(r'\[[^\]]*\]',' ',term).strip()
        name=re.search(r'([A-Za-z_]\w*)\s*$',term)
        if not name or not direction:raise ValueError((module['name'],term))
        result[name[1]]=direction
    return result

def top_bindings(inst):
    raw=(repo/mods['lpu_top']['file']).read_text('utf-8-sig')
    raw=re.sub(r'//[^\n]*|/\*[\s\S]*?\*/',lambda m: re.sub(r'[^\n]',' ',m[0]),raw)
    start=re.search(r'\b'+re.escape(inst['name'])+r'\s*\(',raw).end()
    pos=start; depth=0; terms=[]
    for i in range(start,len(raw)):
        c=raw[i]
        if depth==0 and c in ',)':
            t=raw[pos:i];off=pos+len(t)-len(t.lstrip());line=raw.count('\n',0,off)+1
            terms.append((t.strip(),line));pos=i+1
            if c==')':break
        elif c in '([{':depth+=1
        elif c in ')]}':depth-=1
    child=mods[inst['moduleName']];dirs=directions(child);remaining=dict(dirs);wild=None
    for t,line in terms:
        if t=='.*':wild=line;continue
        m=re.fullmatch(r'\.(\w+)\s*(?:\(([\s\S]*)\))?',t)
        if not m:raise ValueError((inst['name'],t))
        n,expr=m.groups();direction=remaining.pop(n)
        yield n,direction,n if expr is None else ' '.join(expr.split()),'open' if expr=='' else 'explicit',line
    for n,d in remaining.items():
        if wild:
            assert n in directions(mods['lpu_top']),n
            yield n,d,n,'implicit .*',wild
        else:yield n,d,'','omitted',inst['line']

def main():
    ap=argparse.ArgumentParser();ap.add_argument('--reviewed',action='store_true',help='acknowledge a reviewed change to the input RTL');ap.add_argument('--drawio',default=shutil.which('draw.io') or str(Path(os.getenv('ProgramFiles','C:/Program Files'))/'draw.io/draw.io.exe'));args=ap.parse_args()
    prior=OUT/'manifest.json'
    if prior.exists() and json.loads(prior.read_text('utf8'))['sources']!=files and not args.reviewed:
        raise ValueError('RTL changed. Review the affected paths before using --reviewed.')
    OUT.mkdir(exist_ok=True);mx=ET.Element('mxfile',host='Electron')
    with tempfile.TemporaryDirectory() as td:
        s=Path(td)/'xml';s.mkdir();exports=Path(td)/'png';exports.mkdir()
        for no,p in enumerate(pages,1):
            d=E(mx,'diagram',id=p['key'],name=p['title']);d.append(make(p,no))
            solo=ET.Element('mxfile',host='Electron');solo.append(d);serialize(s/(p['key']+'.drawio'),solo)
        serialize(OUT/'lpu-atlas.drawio',mx)
        subprocess.run([args.drawio,'--disable-gpu','-x','-f','png','-e','-b','0','-o',str(exports),str(s)],check=True,timeout=300)
        with zipfile.ZipFile(OUT/'bitmaps.zip','w',zipfile.ZIP_DEFLATED) as z:
            for p in pages:
                img=exports/(p['key']+'.png')
                with Image.open(img) as im:
                    assert im.width>=p['width'] and abs(im.width/im.height-p['width']/p['height'])<.01,(img,im.size)
                    bmp=Path(td)/'page.bmp';im.convert('RGB').save(bmp);z.write(bmp,p['key']+'.bmp')
                shutil.copyfile(img,OUT/img.name)
    with (OUT/'top-bindings.tsv').open('w',encoding='utf-8-sig',newline='') as out:
        writer=csv.writer(out,delimiter='\t');writer.writerow(['instance','module','port','direction','expression','binding','source'])
        for inst in mods['lpu_top']['instances']:
            for n,d,expr,kind,line in top_bindings(inst):
                writer.writerow([inst['name'],inst['moduleName'],n,d,expr,kind,'rtl/lpu_top.sv:'+str(line)])
    manifest={'pages':[{k:p[k] for k in ['key','title','group','scope','width','height','links']} for p in pages],'sources':files}
    (OUT/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=1),encoding='utf8')
if __name__=='__main__':main()
