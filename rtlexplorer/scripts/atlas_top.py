"""Layout of the editable, hierarchical overview. Coordinates are page coordinates;
mxGraph child geometry is serialized relative to its actual RTL parent."""
from html import escape

# Additional vertical space between the two relay chains and the actual FUs.
RELAY_BAND=158
SIZE=(1840,1160+RELAY_BAND)

def relay_ranges(mods,wrapper):
    binding=next(i for i in mods[wrapper]['instances'] if i['name']=='chain')
    params={p['name']:p['resolvedDefault'] for p in mods[binding['moduleName']]['parameters']}
    dims=('MEM_SLICES_PER_HEMISPHERE','MEM_SLICES_PER_GROUP','BANKS_PER_SLICE','MEM_GROUPS_PER_RELAY')
    # The product wrapper only overrides hemisphere and outer-FU count. If it
    # starts configuring MEM geometry, evaluate the new binding before drawing.
    overrides={p['name'] for p in binding['parameterOverrides']}
    if overrides-{'HEMISPHERE_ID','MXM_INSTANCES_PER_HEMISPHERE'}:raise ValueError('Review program relay geometry overrides')
    count,per_group,banks,groups=(params[n] for n in dims)
    if count%per_group:raise ValueError('Review partial MEM group handling in the RTL')
    ranges=[]
    for g in range(0,count//per_group,groups):
        lo=g*per_group;end=min(count,(g+groups)*per_group)
        ranges.append((g,(end-1)//per_group,lo,end-1,lo*banks,end*banks-1))
    return ranges

def draw(r,p,v,edge,mods,head):
    W,H=SIZE
    navy,teal,violet='#172B57','#137477','#74518B'
    ink,muted='#1F3652','#506982'
    paper,blue,green,sand='#F7F9FC','#DFECFA','#E0EFE7','#F6EDCF'
    pos={'1':(0,0,W,H)}; ids={}
    p.update(width=W,height=H,links=[])
    def rich(t,s,c,b=False):
        t=escape(t)
        return '<font face="Microsoft YaHei, Arial" color="'+c+'" style="font-size:'+str(s)+'px">'+('<b>'+t+'</b>' if b else t)+'</font>'
    def cell(key,x,y,w,h,val,style,par='1',link=None,hdr=False):
        parent=ids.get(par,par);px,py,*_=pos[parent]
        i=v(r,x-px,y-py,w,h,val,style);r[-1].set('parent',parent);pos[i]=(x,y,w,h);ids[key]=i
        if link:p['links'].append(dict(x=x,y=y,w=w,h=min(h,55) if hdr else h,to=link))
        return key
    def txt(k,x,y,w,h,t,s=15,c=muted,b=False,align='left',par='1'):
        return cell(k,x,y,w,h,rich(t,s,c,b),'text;html=1;align='+align+';verticalAlign=middle;whiteSpace=wrap;fillColor=none;strokeColor=none;',par)
    def card(k,x,y,w,h,title,sub,fill=blue,par='1',link=None,group=False,bound=False):
        style='html=1;rounded=0;whiteSpace=wrap;strokeWidth=1.5;strokeColor='+('#8191A2;dashed=1' if bound else '#748DA2' if group else navy)+';fillColor='+fill+';'
        style+=('align=left;verticalAlign=top;spacingLeft=12;spacingTop=6;' if group else 'align=center;verticalAlign=middle;')
        val=rich(title,20 if group else 17,ink,True)+'<br>'+rich(sub,13,muted)
        return cell(k,x,y,w,h,val,style,par,link,group)
    def member(mod,name):
        return next(i['moduleName'] for i in mods[mod]['instances'] if i['name']==name)
    def inst(k,mod,name,*args,**kw):
        member(mod,name)
        return card(k,*args,**kw)
    def line(a,b,sa=(.5,1),ta=(.5,0),way=(),control=False,both=False):
        edge(r,ids[a],ids[b],sa,ta,control,way)
        if both:r[-1].set('style',r[-1].get('style')+';startArrow=block;startFill=1;')
    def side(a,b,control=False,both=False):
        line(a,b,(1,.5),(0,.5),control=control,both=both)
    T='lpu_top';F=member(T,'u_half');P=member(T,'u_program_control');L=member(P,'u_program_loader')
    cell('paper',0,0,W,H,'','strokeColor=none;fillColor='+paper)
    cell('rule',0,0,W,7,'','strokeColor=none;fillColor='+teal)
    txt('brand',36,19,1100,24,'LPU   /   RTL CONNECTION ATLAS     ·     01  系统总览',14,teal,True)
    txt('title',34,48,1360,54,'从 Host 到执行阵列',38,navy,True)
    txt('subtitle',37,108,1750,25,'lpu_top   /   两侧各一个半球；VXM、QCTL 及 DMA 直属顶层。实框按 RTL 归属嵌套；虚框为接口或阅读分组。下方展示原生执行路径，不代表所有参数分支同时启用。',16)
    txt('rev',1460,36,340,32,'VMODEL 工作树   /   HEAD '+head[:7],17,muted,True,'right')
    card('host',48,157,302,57,'Host · 程序与生命周期','command write  /  load  /  start  /  reset','#F0F3F7',bound=True)
    card('axiport',649,157,205,57,'外部 AXI 主接口','m_axi_*    ·    AR/R · AW/W/B','#F0F3F7',link='ddr',bound=True)
    card('iohost',943,157,650,57,'Host · 搬运任务入口','dma_desc_*     /     expert_*     /     peer_cmd_*','#F0F3F7',bound=True)
    card('io',889,245,914,318,'','','#FAFCFD',group=True,bound=True)
    txt('ioh',1100,249,370,27,'Host 侧搬运与准入',19,ink,True,'center',par='io')
    txt('ios',1100,276,370,21,'阅读分组 · 八个直属实例',13,muted,False,'center',par='io')
    inst('pc',T,'u_program_control',35,270,325,287,'程序控制','u_program_control','#ECF4F1',group=True,link='load')
    inst('loader',P,'u_program_loader',52,336,292,204,'程序装载子系统','u_program_loader','#FAFCFA',par='pc',group=True)
    inst('path',L,'u_load_path',66,402,264,41,'指令 DMA 与重组','u_load_path',sand,par='loader',link='idma')
    inst('dist',L,'u_distributor',66,482,264,44,'东西程序分发','u_distributor',green,par='loader',link='load')
    line('path','dist');txt('word',209,447,98,25,'load_word_*',13,teal,par='loader')
    inst('pa',T,'u_program_axi_read',409,283,183,60,'程序读适配','u_program_axi_read',link='axi')
    inst('ax',T,'u_shared',649,283,205,60,'共享 AXI','u_shared',link='axi')
    inst('ep',T,'u_epoch',649,474,205,60,'生命周期控制','u_epoch',green,link='epoch')
    for k,n,x,y,w,title,dest,fill in [
        ('data','u_data',916,310,168,'数据 DMA','data',blue),('ws','u_weight_schedule',1151,310,204,'权重调度','weights',green),('ex','u_expert',1442,310,177,'专家装载','weights',blue),
        ('rt','u_transport_native_router',916,404,204,'Native MEM 路由','transport',blue),('wa','u_transport_wave_arbiter',1161,404,209,'波次仲裁','transport',green),('pe','u_peer_subsystem',1442,404,177,'Peer','peer',blue),
        ('ct','u_transport_control',916,493,204,'执行边界控制','transport',green),('ad','u_transport_context_admission',1161,493,247,'上下文准入','transport',green)]:
        inst(k,T,n,x,y,w,52,title,n,fill,par='io',link=dest)
    card('link',1657,404,128,52,'Peer 链路','TX / RX / credit','#F0F3F7',par='io',bound=True)
    line('host','pc',(.5,1),(164/325,0),control=True)
    line('axiport','ax',(.5,1),(.5,0),both=True)
    line('iohost','data',(.10,1),(.55,0),way=[(1008,235),(1008.4,235)])
    line('iohost','ex',(.9,1),(.49,0))
    line('iohost','pe',(1,.5),(1,.27),way=[(1638,185.5),(1638,418.04)],control=True)
    line('pc','pa',(1,43/287),(0,.5),both=True)
    side('pa','ax',both=True)
    txt('read',392,352,472,29,'读请求 →   command_*  /  pv, pa       ←  rsp_*  /  prv, pd',14,teal,True)
    line('data','ax',(0,.5),(1,.85),way=[(882,336),(882,334)],both=True)
    line('ex','ws',(0,.5),(1,.5));line('ws','data',(0,.5),(1,.5))
    txt('excmd',1356,304,83,26,'ex_cmd',13,teal,True,'center')
    txt('scdesc',1085,304,63,26,'sc_*',13,teal,True,'center')
    line('data','rt',(.5,1),(84/204,0),both=True)
    line('pe','wa',(0,.5),(1,.5));line('wa','rt',(0,.5),(1,.5),control=True)
    line('pe','rt',(.40,0),(.78,0),way=[(1512.8,381),(1075.12,381)],both=True)
    txt('ip',1210,364,220,18,'peer_req / ip_req  ⇄  return',12,teal)
    side('pe','link',both=True)
    line('ad','pe',(1,.5),(.5,1),way=[(1530.5,519)],control=True)
    line('ad','ct',(0,.5),(1,.5),control=True)
    txt('permlab',1430,493,93,23,'permit',12,violet,True,'center')
    txt('peerimem',1420,530,361,22,'PEER_IMEM：旁接东侧 endpoint_load[0]',13,muted)
    line('ep','ct',(1,.75),(0,.5),control=True)
    # Start permit and load permission: host gates the loader, not the execution datapath.
    line('ct','pc',(.38,1),(1,.84),way=[(993.52,573),(386,573),(386,511.08)],control=True)
    txt('permit',440,542,355,24,'load_permitted  /  start_permit',14,violet,True)
    txt('epoch-note',418,393,434,53,'Epoch 给出 admit_epoch / cancel_transport；执行边界控制同时决定程序启动和数据 DMA 的 data_enable。',15)
    txt('dtag',915,457,470,29,'D   路由 ⇄ MEM：route_req / native_ret，按 route_half 选侧',13,teal,True)
    txt('peopt',1554,474,240,22,'ENABLE_PEER=1 时启用链路',13)
    card('cluster',30,605,1780,483+RELAY_BAND,'执行区域 · 阅读分组','两个半球 + 中央共享单元','#F0F5FA',group=True,link='cluster',bound=True)
    txt('run',106,557,147,45,'start ↓  /  started、drained ↑',13,violet,True)
    # R0 is nearest the distributor (centre); R6 faces the outer units.
    wrapper=member(F,'u_relay');chain=member(wrapper,'chain');member(chain,'u_relay')
    ranges=relay_ranges(mods,wrapper)
    for k,h,x in [('west',1,59),('east',0,1093)]:
        inst(k+'half',T,'u_half',33 if h else 1040,687,765,535,
             '','','#F8FAFC',par='cluster',group=True)
        txt(k+'half-label',452 if h else 1050,933,280,37,
            ('西' if h else '东')+'半球 · gen_hemisphere['+str(h)+'].u_half',15,ink,True,'center',par=k+'half')
        dest=k+'-mem';wrap=k+'relay';ch=k+'chain';bus=k+'banks';tail=k+'tail'
        title=('西侧' if h else '东侧')+'程序分发   /   u_half.u_relay'
        card(wrap,x,706,686,218,'','','#FAFCFD',par=k+'half',bound=False)
        txt(k+'name',x+118,709,450,27,title,18,ink,True,'center',par=wrap)
        txt(k+'key',x+92,736,502,21,'chain.gen_relay[i].u_relay    ·    G = group，S = slice，B = 半球内 bank',13,muted,False,'center',par=wrap)
        cell(ch,x+5,761,676,126,'','rounded=0;strokeColor=#B2C3CD;fillColor=#F5F8FB;',wrap)
        step=670/len(ranges); bw=step-17
        for i,(g0,g1,s0,s1,b0,b1) in enumerate(ranges):
            sx=x+13+(len(ranges)-1-i if h else i)*step
            key=k+'r'+str(i);tap=key+'tap'
            card(key,sx,770,bw,44,'R'+str(i),'G'+str(g0)+(('–'+str(g1)) if g1!=g0 else ''),sand,par=ch,link=dest)
            card(tap,sx-1,836,bw+2,46,'S'+str(s0)+'–'+str(s1),'B'+str(b0)+'–'+str(b1),'#E7F1EB',par=ch,link=dest)
            line(key,tap)
            if i:line(k+'r'+str(i-1),key,(int(not h),.5),(int(h),.5))
            if i==0:entry=sx+bw/2
        card(bus,x+7,893,672,26,f'本侧 MEM iMEM 端口  ·  bank_valid[{ranges[-1][-1]}:0]','',green,par=wrap,link=dest)
        for i in range(len(ranges)):
            tap=k+'r'+str(i)+'tap';tx,_,tw,_=pos[ids[tap]]
            line(tap,bus,(.5,1),((tx+tw/2-x-7)/672,0))
        # Nonlocal MEM records are forwarded; legal SXM/MXM records traverse
        # every stage and leave the validated outer endpoint, not a MEM tap.
        tx=97 if h else 1392
        card(tail,tx,939,350,44,'链尾译码  ·  SXM / MXM','outer_endpoint  →  fu_valid','#F0F3F7',par='cluster',bound=True)
        margin=x-10 if h else x+696
        line(k+'r'+str(len(ranges)-1),tail,(int(not h),.5),(int(not h),.5),way=[(margin,792),(margin,961)])
        rootx=261.36 if h else 290.4; tr=333.4 if h else 1367.4; y=581 if h else 588
        # Branch east-side VXM before entry. This pin is NOT a relay stage.
        pin=k+'in'
        cell(pin,entry-3,696,6,6,'','ellipse;fillColor='+teal+';strokeColor=none;',par='cluster')
        line('dist',pin,(.74 if h else .85,1),(.5,0),way=[(rootx,y),(tr,y),(tr,687),(entry,687)])
        line(pin,k+'r0')
    txt('epload',1390,570,390,26,'endpoint_load_* ↓   /   endpoint_commit_* ↑',14,teal,True)
    inst('qctl',T,'u_qctl_fabric',428,624,316,53,'QCTL · 独立队列控制网','u_qctl_fabric   /   ENABLE_QCTL',green,par='cluster',link='qctl')
    txt('qctli',41,661,285,24,'QCTL：分区 / 事件  →  队列使能与周期',13,violet,True,par='cluster')
    card('native',775,625,298,61,'原生 MEM 端口 · 按半球选通','dma_req_i / dma_ret_o / dma_rdata_o','#FAFCFD',par='cluster',bound=True)
    line('rt','native',(0,.51),((874-775)/298,0),way=[(874,430.52),(874,608)],both=True)
    inst('execctl',T,'u_execution_control',1090,624,306,53,'全机启动与排空','u_execution_control',green,par='cluster',link='epoch')
    line('pc','execctl',(.18,1),(.62,0),way=[(93.5,599),(1279.72,599)],control=True,both=True)
    txt('generate',1413,620,350,66,'下方左右为半球模板：西 h=1、东 h=0。MXM 画原生分支，实例数由 ACTIVE_MXMS 决定。',14,muted,par='cluster')
    # Symmetric lanes reflect instance templates. MEM/VXM frontends are children
    # of those subsystems; MXM/SXM schedulers instead live at cluster level.
    kinds=['mxm','sxm','mem','vxm','mem','sxm','mxm']
    for i,kind in enumerate(kinds):
        x=56+i*252; k='k'+str(i); h=int(i<3); dest=('west-' if h else 'east-')+kind if kind!='vxm' else 'vxm'
        n={'mem':'u_mem_subsystem','sxm':'u_sxm_fifo','mxm':'u_execution','vxm':'u_vxm_subsystem'}[kind]
        owner=T if kind=='vxm' else F
        typ=member(owner,n); container=k+'wrap';fe=k+'fe';core=k+'core'
        inside=kind in ('mem','vxm')
        sy=(816 if inside else 948)+RELAY_BAND
        inst(container,owner,n,x,sy,212,1063+RELAY_BAND-sy,kind.upper()+(' · 中央' if i==3 else ' · 西' if h else ' · 东'),
             'g_native.u_execution' if kind=='mxm' else n,'#E7EFF8',par=('cluster' if inside and kind=='vxm' else ('westhalf' if h else 'easthalf')),link=dest,group=True)
        fpar=container if inside else ('westhalf' if h else 'easthalf')
        fmod=typ if inside else F
        fn={'mem':'u_frontend','vxm':'u_frontend','sxm':'u_calendar','mxm':'u_issue_frontend'}[kind]
        ft={'mem':'Bank iMEM 前端','vxm':'队列 iMEM 前端','sxm':'SXM 发射日历','mxm':'iMEM / 发射前端'}[kind]
        inst(fe,fmod,fn,x+10,875+RELAY_BAND,192,55,ft,fn,sand,par=fpar,link=dest)
        cn={'mxm':'u_core','sxm':'boundary','mem':'u_native_mem','vxm':'u_execution'}[kind]
        inst(core,typ,cn,x+10,1015+RELAY_BAND,192,40,{'mxm':'矩阵计算核','sxm':'双向 SR 边界','mem':'原生 MEM / SRF','vxm':'向量执行核'}[kind],cn,blue,par=container,link=dest)
        if kind=='mem':
            west=bool(h); wx=x+(103 if west else 6)
            inst(k+'wave',typ,'u_mem_wave',wx,949+RELAY_BAND,103,47,'DMA wave','u_mem_wave',blue,par=container,link=dest)
            cx=788 if west else 1047
            line('native',k+'wave',((cx-775)/298,1),(int(west),.5),way=[(cx,972.5+RELAY_BAND)],both=True)
            xf=.22 if west else .78
            line(fe,core,(xf,1),(xf,0),control=True)
            line(k+'wave',core,(.5,1),((wx+51.5-x-10)/192,0),both=True)
        elif inside:
            line(fe,core,control=True)
            txt(k+'issue',x+115,938+RELAY_BAND,94,44,'经指令控制',12,violet,par=container)
        else:line(fe,container,control=True)
        sidekey='west' if h else 'east'
        if kind in ('mxm','sxm'):
            tail=sidekey+'tail';lx,_,lw,_=pos[ids[tail]]
            line(tail,fe,((x+106-lx)/lw,1),(.5,0),control=False)
        elif kind=='mem':
            bus=sidekey+'banks';bx,_,bw,_=pos[ids[bus]];fx=x+178
            line(bus,fe,((fx-bx)/bw,1),((fx-x-10)/192,0))
        else:
            ex,_,ew,_=pos[ids['eastin']];vx=x+10+.88*192
            line('eastin',fe,(0,.5),(.88,0),way=[(vx,699)])
            txt('raw',vx-142,760,134,35,'RAW96 旁路',14,teal,True,'right',par='cluster')
    for i in range(6):
        line('k'+str(i)+'wrap','k'+str(i+1)+'wrap',(1,(990+RELAY_BAND-pos[ids['k'+str(i)+'wrap']][1])/pos[ids['k'+str(i)+'wrap']][3]),(0,(990+RELAY_BAND-pos[ids['k'+str(i+1)+'wrap']][1])/pos[ids['k'+str(i+1)+'wrap']][3]),both=True)
    txt('legend',36,1099+RELAY_BAND,1780,43,'青色箭头：程序字或数据（双箭头为请求与返回或两条相反方向的流）     ·     紫色虚线：准入与发射控制     ·     底行水平双箭头：相邻 FU 的双向流     ·     时钟、复位与 READY 省略',16,muted)

