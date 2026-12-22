// Physical-fabric and DDR models terminate the D-plane boundary only.
// This regression does not claim actual SRAM or compute coverage.
module ddata_tb import lpu_dma_abi_pkg::*,lpu_dma_topology_pkg::*; #(
  parameter int T=4,O_R=24,O_W=16,localparam int F=8,V=8*T
);
  logic clk_i=0,rst_ni=0;
  always #1 clk_i=~clk_i;
  logic [15:0] valid,bad,take,completed,failed,isolated,busy;
  logic [15:0][7:0] signal_id;
  d_desc_t desc[16];
  mc_in_t axi_i[16];mc_out_t axi_o[16];
  native_req_t ld[16],st[16];native_rsp_t ld_rsp[16],st_rsp[16];
  logic enabled,wr,wbad,rbad;
  logic [15:0] wa,ra;
  logic [31:0] wd,rd;
  logic [4*F-1:0] protect,readable,external_claim,inflight,reader_mask,reader_enter;
  logic reader_fault;
  logic [1:0] page_free,page_credit=3;
  wire page_watch;
  lpu_dma_data_ports #(.T(T),.F(F),.ROWS(1024),.O_R(O_R),.O_W(O_W)) dut(.*);
  function automatic logic [7:0] pat(input int n);
    return 8'((n*13)^(n>>5)^(n>>11));
  endfunction
  function automatic logic [255:0] beat(input int addr);
    for(int i=0;i<32;i++)beat[i*8+:8]=pat(addr+i);
    if(addr=='h12000)beat[63:32]=3;
  endfunction
  int cycle;
  int src[16],step[16],expect_row[16],launched[16],confirmed[16],expected[16];
  int txbase,txstep,txrow,txn,txexpected,txbytes,txbeats,txburst;
  int ars[16],aws,rs[16],bs,peakr[16],peakw,dual[16],wfirst,overlap[16];
  int expected_port[16],packed_returns;
  bit check_page;
  bit pause[16],hold_aw,fault_r,fault_b,unknown_r,unknown_b;
  bit early_last,late_last,hold_ar,fault_west;
  int cq[16],errs[16];
  logic [7:0] observed[16][256];
  always @(posedge clk_i)if(rst_ni)begin
    cycle<=cycle+1;
    if(cycle>40000)$fatal(1,"timeout busy=%h iso=%h tick=%0d",busy,isolated,cycle);
    for(int p=0;p<16;p++)if(completed[p])begin
      observed[p][cq[p]]=signal_id[p];cq[p]++;errs[p]+=int'(failed[p]);
    end
  end
  for(genvar p=0;p<16;p++)begin:g_model
    if(p<2||p==8)begin
      int raddr[256],due[256],left[256],bdue[256],bbank[2];
      int pending,bcount,chosen,delay_count,bank_pipe[2][32],write_count;
      logic [255:0] stores[8];
      logic [7:0] store_valid;
      logic [31:0] commit_pipe[2];
      // Migrated lane-context and shared-W assertions: observable AXI
      // beats and held Native requests, not the retired shared selector.
      bit aw_hold,w_hold,ar_hold,store_hold;
      ax_t aw_prev,ar_prev;
      w_t w_prev;
      native_req_t store_prev;
      d_desc_t store_context;
      always @(posedge clk_i)begin
        if(!rst_ni)begin aw_hold=0;ar_hold=0;w_hold=0;store_hold=0;end
        else begin
          if(aw_hold&&(!axi_o[p].awvalid||axi_o[p].aw!==aw_prev))$fatal(1,"AW changed on stall");
          if(ar_hold&&(!axi_o[p].arvalid||axi_o[p].ar!==ar_prev))$fatal(1,"AR changed on stall");
          if(w_hold&&(!axi_o[p].wvalid||axi_o[p].w!==w_prev))$fatal(1,"W changed on stall");
          if(store_hold&&st[p].valid&&(st[p]!==store_prev||
             dut.g_port[p].port_i.writes.saved!==store_context))$fatal(1,"store identity on stall");
          aw_prev=axi_o[p].aw;ar_prev=axi_o[p].ar;w_prev=axi_o[p].w;
          store_prev=st[p];store_context=dut.g_port[p].port_i.writes.saved;
          aw_hold=axi_o[p].awvalid&&!axi_i[p].awready;
          ar_hold=axi_o[p].arvalid&&!axi_i[p].arready;
          w_hold=axi_o[p].wvalid&&!axi_i[p].wready;
          store_hold=st[p].valid&&!st_rsp[p].ready;
        end
      end
      ax_t aw_q;
      bit aw_seen,w_seen;
      logic [31:0] addr_q;
      int wb,wp;
      int rsp_age;
      // Deterministic long latency and descending ready ID arbitration. ID0
      // initially forms a hole; all other IDs can be reused ahead of it.
      always @(negedge clk_i)begin
        axi_i[p]='0;ld_rsp[p]='0;st_rsp[p]='0;
        if(rst_ni)begin
          axi_i[p].arready=!hold_ar&&cycle%51!=0;
          axi_i[p].awready=!hold_aw&&cycle%17!=0;
          axi_i[p].wready=cycle%7!=1;
          ld_rsp[p].ready=!pause[ld[p].bank[3:0]];
          st_rsp[p].ready=cycle%13!=1;
          for(int j=0;j<2;j++)ld_rsp[p].ret[j]=commit_pipe[j][0];
          st_rsp[p].ret[0]=store_valid[0];st_rsp[p].data=stores[0];
          chosen=-1;
          for(int id=0;id<O_R;id++)if(left[id]>0&&due[id]<=cycle)chosen=id;
          if(chosen>=0)begin
            axi_i[p].rvalid=1;
            axi_i[p].r='{beat(raddr[chosen]),8'(chosen),(fault_r||fault_west&&p==8)?2'd2:2'd0,
              early_last?1'b1:late_last?1'b0:left[chosen]==1};
          end
          if(p==0&&unknown_r)begin axi_i[p].rvalid=1;axi_i[p].r.id=255;end
          for(int id=0;id<O_W;id++)if(bdue[id]!=0&&bdue[id]<=cycle)begin
            axi_i[p].bvalid=1;axi_i[p].b='{8'(id),fault_b?2'd2:2'd0};
          end
          if(unknown_b&&p==1)begin axi_i[p].bvalid=1;axi_i[p].b.id=255;end
        end
      end
      always @(posedge clk_i)begin
        if(!rst_ni)begin
          store_valid=0;commit_pipe[0]=0;commit_pipe[1]=0;
          for(int i=0;i<256;i++)begin left[i]=0;bdue[i]=0;end
          pending=0;bcount=0;aw_seen=0;w_seen=0;wb=0;wp=0;
        end else begin
          if(axi_o[p].arvalid&&axi_i[p].arready)begin
            int id,n,addr;
            id=axi_o[p].ar.id;n=int'(axi_o[p].ar.len)+1;addr=axi_o[p].ar.addr;
            if(id>=O_R||left[id]!=0||addr%32||n>32||(addr%4096)+32*n>4096||
               axi_o[p].ar.size!=5||axi_o[p].ar.burst!=1)$fatal(1,"bad AR");
            // The initial strided run must reach *each* compiled O_R, not
            // test a 48-ID geometry against a 30-cycle latency ceiling.
            left[id]=n;raddr[id]=addr;
            due[id]=cycle+(ars[p]==0?250:ars[p]<128&&O_R>24?O_R+6:30);
            ars[p]++;pending++;if(pending>peakr[p])peakr[p]=pending;
          end
          if(axi_i[p].rvalid&&axi_o[p].rready&&!unknown_r)begin
            int id;id=axi_i[p].r.id;left[id]--;raddr[id]+=32;rs[p]++;
            if(!left[id])pending--;
            if(T==2&&left[id]>0)packed_returns++;
          end
          if(axi_o[p].awvalid&&axi_i[p].awready)begin
            if(aw_seen||axi_o[p].aw.id>=O_W||bdue[axi_o[p].aw.id]!=0)$fatal(1,"AW ID");
            aw_q=axi_o[p].aw;aw_seen=1;aws++;
            if(aw_q.addr!=((txbase+wp*txstep)&~31)||aw_q.len>=32||
               aw_q.addr%4096+32*(aw_q.len+1)>4096)
              $fatal(1,"AW address got=%h exp=%h len=%0d base=%h wp=%0d bytes=%0d",aw_q.addr,
                ((txbase+wp*txstep)&~31),aw_q.len,txbase,wp,txbytes);
          end
          if(axi_o[p].wvalid&&axi_i[p].wready)begin
            int offset,n;
            logic [31:0] mask;
            if(!aw_seen)wfirst++;
            offset=txbase+(txbytes/V)*txstep;
            n=(T==2&&txstep==16&&offset%32==0&&txexpected*V-txbytes>16)?32:V;
            mask=(32'hffff_ffff>>(32-n))<<(offset%32);
            if(axi_o[p].w.strb!==mask)$fatal(1,"WSTRB got %08h exp %08h",axi_o[p].w.strb,mask);
            for(int j=0;j<n;j++)if(axi_o[p].w.data[8*(offset%32+j)+:8]!==pat(offset+j))
              $fatal(1,"W byte %0d:%0d",txbytes,j);
            txbytes+=n;wb++;txbeats++;
            if(axi_o[p].w.last)w_seen=1;
          end
          if(w_seen&&aw_seen)begin
            if(aw_q.len+1!=wb)$fatal(1,"WLAST");
            bdue[aw_q.id]=cycle+(O_W==32?64:45)+(aw_q.id==0?17:0);
            bcount++;if(bcount>peakw)peakw=bcount;
            txburst++;wp=txbytes/V;wb=0;aw_seen=0;w_seen=0;
          end
          if(axi_o[p].bready&&axi_i[p].bvalid&&!unknown_b)begin
            bdue[axi_i[p].b.id]=0;bs++;bcount--;
          end
          if(!axi_o[p].awvalid&&!axi_o[p].wvalid&&txbytes==0)wp=0;
          if(ld_rsp[p].ret==3)dual[p]++;
          for(int j=0;j<2;j++)begin
            if(commit_pipe[j][0])confirmed[bank_pipe[j][0]]++;
            commit_pipe[j]=commit_pipe[j]>>1;
            for(int z=0;z<31;z++)bank_pipe[j][z]=bank_pipe[j][z+1];
          end
          if(ld[p].valid&&ld_rsp[p].ready)begin
            int bank,k,at,lat,c;
            bank=ld[p].bank;k=launched[bank];c=ld[p].ctx;
            if(check_page&&(!protect[bank+2*F*(p/8)]||readable[bank+2*F*(p/8)]||
               p!=expected_port[bank]))$fatal(1,"weight grant port=%0d bank=%0d",p,bank);
            at=src[bank]+k*step[bank];lat=bank==4?17:5;
            if(bank==5&&confirmed[4]<expected[4])overlap[p]++;
            if(k>=expected[bank]||ld[p].row!=expect_row[bank]+k)$fatal(1,"native row bank=%0d k=%0d",bank,k);
            for(int j=0;j<V;j++)if(ld[p].data[8*j+:8]!==pat(at+j))
              $fatal(1,"LD data bank=%0d vector=%0d byte=%0d got %02h expected %02h",bank,k,j,ld[p].data[8*j+:8],pat(at+j));
            if(commit_pipe[c][lat])$fatal(1,"return collision");
            commit_pipe[c][lat]=1;bank_pipe[c][lat]=bank;launched[bank]++;
          end
          store_valid=store_valid>>1;
          for(int j=0;j<7;j++)stores[j]=stores[j+1];
          if(st[p].valid&&st_rsp[p].ready)begin
            if(st[p].bank!=7||st[p].row!=txrow+txn||txn>=txexpected)$fatal(1,"store row");
            for(int j=0;j<V;j++)stores[6][8*j+:8]=pat(txbase+txn*txstep+j);
            store_valid[6]=1;txn++;
          end
        end
      end
    end else begin
      assign axi_i[p]='0;assign ld_rsp[p]='0;assign st_rsp[p]='0;
    end
  end
  function automatic d_desc_t direct(input int op,bank,row,addr,n,stride,tag);
    d_desc_t d;
    d='0;d.opcode=op;d.bank=bank;d.row=row;d.row_step=1;d.addr=addr;
    d.count=n;d.stride=stride;d.stream=24;d.signal_id=tag;
    return d;
  endfunction
  task automatic expect_load(input int bank,row,addr,n,stride);
    src[bank]=addr;step[bank]=stride;expected[bank]=n;expect_row[bank]=row;
    launched[bank]=0;confirmed[bank]=0;
  endtask
  task automatic expect_store(input int row,addr,n,stride);
    txbase=addr;txstep=stride;txrow=row;txexpected=n;
    txn=0;txbytes=0;txburst=0;txbeats=0;
  endtask
  task automatic post(input int p,input d_desc_t d);
    @(negedge clk_i);desc[p]=d;valid[p]=1;
    do @(posedge clk_i);while(!take[p]);
    @(negedge clk_i);valid[p]=0;
  endtask
  task automatic csr(input int a,v,input bit reject=0);
    @(negedge clk_i);wa=a;wd=v;wr=1;
    @(posedge clk_i);if(wbad!==reject)$fatal(1,"CSR %h word=%h reject=%b",a,v,wbad);
    @(negedge clk_i);wr=0;
  endtask
  task automatic wait_cq(input int p,n,e);
    while(cq[p]<n)@(negedge clk_i);
    if(cq[p]!=n||errs[p]!=e)$fatal(1,"CQ %0d=%0d/%0d expected=%0d/%0d",p,cq[p],errs[p],n,e);
  endtask
  initial begin
    int before_ar,goal,ne;
    ax_t stable_ar;
    d_desc_t d;
    cycle=0;valid=0;bad=0;enabled=1;wr=0;inflight=0;external_claim=0;reader_mask=0;ra=0;
    reader_fault=0;reader_enter=0;
    for(int i=0;i<16;i++)desc[i]='0;
    repeat(5)@(negedge clk_i);rst_ni=1;
    expect_load(4,11,'h1000,145,64);expect_load(5,91,'h8fe0,67,V);
    expect_store(133,'h20000,97,64);pause[4]=1;hold_aw=1;
    post(0,direct(DIRECT_LOAD,4,11,'h1000,145,64,1));
    post(0,direct(DIRECT_LOAD,5,91,'h8fe0,67,V,2));
    post(0,direct(DIRECT_STORE,7,133,'h20000,97,64,3));
    repeat(360)@(negedge clk_i);
    if(cq[0]!=0||ars[0]!=128||wfirst==0)$fatal(1,"credit/hold AR=%0d CQ=%0d Wfirst=%0d",ars[0],cq[0],wfirst);
    pause[4]=0;hold_aw=0;
    wait_cq(0,3,0);
    for(int i=0;i<3;i++)if(observed[0][i]!=i+1)$fatal(1,"CQ order");
    if(peakr[0]!=O_R||peakw!=O_W||!dual[0]||!overlap[0]||txbytes!=97*V||
       confirmed[4]!=145||confirmed[5]!=67||aws!=bs)$fatal(1,"coverage R%0d W%0d dual%0d overlap%0d",peakr[0],peakw,dual[0],overlap[0]);
    $display("PIPE R=%0d B=%0d hole AR=128 same-edge-ret=%0d Wfirst=%0d",peakr[0],peakw,dual[0],wfirst);
    goal=3;ne=0;
    for(int n=1;n<=33;n+=n==1?30:1)begin
      int addr;
      addr='h30000-V;
      expect_load(4,10,addr,n,V);expect_store(21,addr,n,V);
      post(0,direct(DIRECT_LOAD,4,10,addr,n,V,11));
      post(0,direct(DIRECT_STORE,7,21,addr,n,V,12));
      goal+=2;wait_cq(0,goal,ne);
      if(txbytes!=n*V||confirmed[4]!=n||txburst!=(n==1?1:2))$fatal(1,"split n=%0d",n);
    end
    hold_ar=1;
    expect_load(4,8,'h10600,9,V);
    d=direct(INDEXED_LOAD,4,8,'h10000,9,V,13);d.ext[63:0]='h12004;d.ext[95:64]=5;
    post(0,d);
    while(!axi_o[0].arvalid)@(negedge clk_i);
    stable_ar=axi_o[0].ar;
    repeat(64)begin
      @(negedge clk_i);if(!axi_o[0].arvalid||axi_o[0].ar!==stable_ar)$fatal(1,"AR hold");
    end
    hold_ar=0;goal++;wait_cq(0,goal,ne);
    if(confirmed[4]!=9)$fatal(1,"index");
    before_ar=ars[0];d.ext[95:64]=3;post(0,d);goal++;ne++;wait_cq(0,goal,ne);
    if(ars[0]!=before_ar+1)$fatal(1,"out of bound index escaped");
    fault_r=1;d.ext[95:64]=4;post(0,d);goal++;ne++;wait_cq(0,goal,ne);fault_r=0;
    if(ars[0]!=before_ar+2)$fatal(1,"bad metadata escaped");
    before_ar=ars[0];d.addr=64'hffff_ffff_ffff_ffe0;post(0,d);
    d=direct(DIRECT_LOAD,4,20,0,9,V,13);d.stream=30;post(0,d);
    goal+=2;ne+=2;wait_cq(0,goal,ne);
    if(ars[0]!=before_ar)$fatal(1,"malformed side effect");
    $display("SPLIT 1/31/32/33 index/overflow/unwired checked CQ=%0d",goal);
    check_page=1;expected_port[5]=1;
    csr('h2800,7);csr('h2808,1);csr('h2840,48);csr('h2860,64);
    csr('h2828,0);csr('h2830,30000);
    csr('h2838,(2<<11)|1);csr('h283c,1);csr('h2880,0);csr('h2880,2);
    for(int s=0;s<2;s++)begin
      csr('h2880,'h80000+s*4096);csr('h2880,0);csr('h2880,35);csr('h2880,0);
      csr('h2880,2);csr('h2880,s);csr('h2880,11+s*80);csr('h2880,24+s);
      expect_load(4+s,11+s*80,'h80000+s*4096,35,V);
    end
    d=direct(BG_WEIGHT_LOAD,6,5,'h40000,5,V,14);d.lease=1;d.mask_idx=1;
    d.ext[63:0]=7;d.ext[127:64]=11;d.ext[255:192]=30000;
    expect_load(6,5,'h40000,5,V);post(0,d);goal++;wait_cq(0,goal,ne);
    if(!readable[6]||confirmed[6]!=5)$fatal(1,"BG publication");
    d='0;d.opcode=EXPERT_LOAD;d.ext[63:0]=7;d.ext[127:64]=12;d.ext[170:139]='h3000000;
    pause[4]=1;post(0,d);
    while(confirmed[5]!=35)@(negedge clk_i);
    if(readable[4]||readable[5]||!protect[4]||!protect[5]||cq[0]!=goal||confirmed[4]!=0||
       !dut.pages.pending[0]||!dut.pages.pending[1]&& !dut.pages.returned[1])$fatal(1,"early publication");
    csr('h281c,11);reader_mask[6]=1;csr('h2824,1,1);reader_mask[6]=0;csr('h2824,1);
    if(protect[6]||!protect[4])$fatal(1,"wrong slot release");
    pause[4]=0;goal++;wait_cq(0,goal,ne);
    if(!readable[4]||!readable[5]||confirmed[4]!=35||cq[1]!=0)$fatal(1,"expert commit/CQ");
    before_ar=ars[0]+ars[1];post(0,d);goal++;wait_cq(0,goal,ne);
    if(ars[0]+ars[1]!=before_ar)$fatal(1,"resident miss");
    csr('h2824,0,1);csr('h281c,12);csr('h2824,0);
    if(protect!='0)$fatal(1,"stale ownership");
    $display("PAGE release-other-busy,reader-block,seg1-first,hit checked");
    // Legacy EXP_CROSS maps the second segment to west D0 (not east
    // D0 with an arbitrary stream); EXP_SERIAL uses the same D0 twice.
    for(int west=0;west<2;west++)begin
      expected_port[5]=8*west;
      csr('h2840,16|(1<<(5+2*F*west)));
      csr('h2838,(2<<11)|1);csr('h283c,1);csr('h2880,0);csr('h2880,2);
      for(int j=0;j<2;j++)begin
        csr('h2880,'h80000+j*4096);csr('h2880,0);csr('h2880,35);csr('h2880,west&&j);
        csr('h2880,2);csr('h2880,j);csr('h2880,11+j*80);csr('h2880,24);
        expect_load(4+j,11+j*80,'h80000+j*4096,35,V);
      end
      d.ext[127:64]=13+west;d.signal_id='ha0;
      post(0,d);goal++;wait_cq(0,goal,ne);
      if(!readable[4]||!readable[5+2*F*west]||confirmed[4]!=35||confirmed[5]!=35||
         cq[8]!=0||observed[0][goal-1]!='ha0)$fatal(1,"cross or same D0 page");
      csr('h281c,13+west);csr('h2824,0);
    end
    // A remote child fails while the local head cannot enter Native.
    // Already-issued ARs must drain; the original CQ fails exactly once.
    pause[4]=1;fault_west=1;before_ar=ars[8];
    expect_load(4,11,'h80000,0,V);expect_load(5,91,'h81000,0,V);
    d.ext[127:64]=15;post(0,d);goal++;ne++;wait_cq(0,goal,ne);
    if(ars[8]==before_ar||readable!=0||!protect[4]||!dut.pages.tainted[0]||
       dut.pages.pending!=0||cq[8]!=0)$fatal(1,"failed expert escaped");
    pause[4]=0;fault_west=0;csr('h281c,15);csr('h2824,0);
    csr('h2840,48);
    // Plans are sealed on the last validated segment. A missing final word
    // does not expose the plan or allow a first data AR.
    for(int n=1;n<=256;n+=n==1?7:n==8?24:n==32?224:1)begin
      int tick;
      csr('h2838,(n<<11)|1);csr('h283c,1);csr('h2880,0);csr('h2880,n);
      d.ext[127:64]=20+n;before_ar=ars[0];
      for(int j=0;j<n;j++)begin
        csr('h2880,'ha0000+64*j);csr('h2880,0);csr('h2880,1);csr('h2880,0);
        csr('h2880,2);csr('h2880,0);csr('h2880,10+j);
        if(j+1==n)begin
          post(0,d);goal++;ne++;wait_cq(0,goal,ne);
          if(ars[0]!=before_ar||protect!=0)$fatal(1,"incomplete plan");
        end
        csr('h2880,24);
      end
      expect_load(4,10,'ha0000,n,64);
      tick=cycle;post(0,d);goal++;wait_cq(0,goal,ne);
      if(confirmed[4]!=n||!readable[4]||ars[0]-before_ar!=n)$fatal(1,"plan n=%0d",n);
      $display("EXPERT segments=%0d issue-to-CQ=%0d AR=%0d commit=%0d",n,cycle-tick,ars[0]-before_ar,confirmed[4]);
      csr('h281c,20+n);csr('h2824,0);
    end
    // Reject a sorted-plan overlap and an out-of-bank segment at install.
    for(int mode=0;mode<2;mode++)begin
      csr('h2838,(2<<11)|1);csr('h283c,1);csr('h2880,0);csr('h2880,2);
      for(int j=0;j<2;j++)begin
        csr('h2880,'hb0000+64*j);csr('h2880,0);csr('h2880,2);csr('h2880,0);
        csr('h2880,mode&&j?F:2);csr('h2880,0);csr('h2880,10+j);csr('h2880,24,j!=0);
      end
    end
    // Error on a weight R: poison the slot, commit no vectors and require
    // explicit matching release. Retrying its old page number must fail.
    d=direct(BG_WEIGHT_LOAD,6,5,'h40000,5,V,14);d.lease=1;d.mask_idx=1;
    d.ext[63:0]=7;d.ext[127:64]=13;d.ext[255:192]=30000;
    fault_r=1;expect_load(6,5,'h40000,0,V);post(0,d);goal++;ne++;wait_cq(0,goal,ne);fault_r=0;
    if(readable[6]||!protect[6]||confirmed[6]!=0)$fatal(1,"bad page escaped");
    csr('h281c,13);csr('h2824,1);before_ar=ars[0];post(0,d);goal++;ne++;wait_cq(0,goal,ne);
    if(ars[0]!=before_ar||protect!=0)$fatal(1,"stale page replay");
    // Legacy BG_EXPIRE: A's blocked Native wave times out, B must still
    // publish on its own port. The failed descriptor contributes no success.
    pause[4]=1;expect_load(4,9,'h50000,0,V);expect_load(6,7,'h60000,8,V);expected_port[6]=1;
    d=direct(BG_WEIGHT_LOAD,4,9,'h50000,8,V,'ha0);d.ext[63:0]=7;
    d.ext[127:64]=300;d.ext[255:192]=cycle+200;post(0,d);
    d=direct(BG_WEIGHT_LOAD,6,7,'h60000,8,V,'ha1);d.lease=1;d.mask_idx=1;d.stream=25;
    d.ext[63:0]=7;d.ext[127:64]=301;d.ext[255:192]=30000;post(1,d);
    wait_cq(1,1,0);
    if(cq[0]!=goal||readable[4]||!readable[6]||confirmed[6]!=8||observed[1][0]!='ha1)
      $fatal(1,"expiry spillover");
    goal++;ne++;wait_cq(0,goal,ne);
    if(confirmed[4]!=0||readable[4]||!readable[6]||isolated!=0||
       (T==2&&packed_returns==0))$fatal(1,"expiry leaked");
    csr('h281c,300);csr('h2824,0);csr('h281c,301);page_credit=1;csr('h2824,1,1);
    if(!readable[6])$fatal(1,"manual free without credit");
    page_credit=3;csr('h2824,1);
    $display("WEIGHT cross,serial,expiry,poison,plan-reject checked");
    pause[4]=0;
    for(int fail_read=0;fail_read<2;fail_read++)begin
      d=direct(BG_WEIGHT_LOAD,4,9,'h50000,8,V,'ha0);d.ext[63:0]=7;
      d.ext[127:64]=310+fail_read;d.ext[255:192]=30000;
      expect_load(4,9,'h50000,8,V);post(0,d);goal++;wait_cq(0,goal,ne);
      csr('h28d0,0,1);csr('h281c,310+fail_read);csr('h28d0,0);
      reader_mask[4]=1;@(negedge clk_i);reader_mask[4]=0;repeat(3)@(negedge clk_i);
      if(!readable[4]||page_free!=0)$fatal(1,"reservation was not a reader");
      reader_mask[4]=1;reader_enter[4]=1;@(negedge clk_i);reader_enter=0;
      csr('h2824,0,1);inflight[4]=1;reader_mask=0;
      repeat(3)@(negedge clk_i);
      if(!readable[4]||page_free!=0)$fatal(1,"reader tail still live");
      if(!fail_read)begin
        page_credit=2;inflight=0;repeat(4)@(negedge clk_i);
        if(page_free||!readable[4]||!page_watch)$fatal(1,"lost deferred free");
        page_credit=3;
      end
      reader_fault=fail_read;inflight=0;@(negedge clk_i);reader_fault=0;
      if(readable[4]||page_free!=(fail_read?0:1)||protect[4]!=fail_read)
        $fatal(1,"automatic release error");
      @(negedge clk_i);if(page_free!=0)$fatal(1,"duplicate release");
      if(fail_read)begin csr('h2824,0);if(page_free!=0)$fatal(1,"tainted page freed as success");end
    end
    $display("PAGE_FREE real reader, reservation-only, tail, failed reader checked");
    check_page=0;
    fault_b=1;expect_store(23,'h90000,1,V);post(0,direct(DIRECT_STORE,7,23,'h90000,1,V,11));
    goal++;ne++;wait_cq(0,goal,ne);fault_b=0;
    unknown_r=1;unknown_b=1;repeat(3)@(negedge clk_i);
    if(isolated!=3)$fatal(1,"unknown RID/BID isolation");
    ra='h2890;@(negedge clk_i);if(rd[31:24]!==8'h83)$fatal(1,"first fault changed");
    ra='h2894;@(negedge clk_i);if(rd[31:24]!==8'h91)$fatal(1,"BID fault missing");
    unknown_r=0;unknown_b=0;
    // A silent gap and then another old response do not revive either ID.
    repeat(8)@(negedge clk_i);
    unknown_b=1;unknown_r=1;repeat(2)@(negedge clk_i);
    if(isolated!==3||take[1:0]!=0||completed[1:0]!=0||cq[0]!=goal)$fatal(1,"old response reused");
    unknown_b=0;unknown_r=0;
    for(int j=0;j<2;j++)begin
      rst_ni=0;repeat(4)@(negedge clk_i);rst_ni=1;
      early_last=j==0;late_last=j==1;
      expect_load(4,0,'hc0000,0,V);
      post(0,direct(DIRECT_LOAD,4,0,'hc0000,j?1:8,V,1));
      repeat(50)@(negedge clk_i);
      if(isolated!=1||confirmed[4]!=0||cq[0]!=goal)$fatal(1,"RLAST boundary");
    end
    $display("PASS D_DATA T=%0d O_R=%0d O_W=%0d cycles=%0d CQ=%0d negative=%0d",T,O_R,O_W,cycle,goal,ne);
    $finish;
  end
endmodule
