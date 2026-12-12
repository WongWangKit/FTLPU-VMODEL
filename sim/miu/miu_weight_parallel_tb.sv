// D-ring boundary test: real CSR, descriptor fetch, weight table, MIU, and DDR.
`timescale 1ns/1ps
module miu_weight_parallel_tb import lpu_miu_cfg_pkg::*; #(parameter int M=4,T=2,parameter bit ARM=0);
  localparam int V=T*8,F=lpu_pkg::mem_slices_per_side_for_tiles(T),NW=2*waves(M),N=41;
  bit clk,rst,stall;logic poison;always #1 clk=~clk;
  lite_in_t ctl;lite_out_t ctl_r;
  mc_out_t tx[M];mc_in_t rx[M];ax_t ar[M],aw[M];w_t w[M];r_t r[M];b_t b[M];
  logic [M-1:0] arv,arr,rv,rr,awv,awr,wv,wr,bv,br,iso;
  logic [NW-1:0] mv,mw,mr,ret,weight_wave;
  logic [NW-1:0][14:0] row;logic [NW-1:0][6:0] bank;
  logic [NW-1:0][4:0] stream;logic [NW-1:0][V*8-1:0] data;
  logic [4*F-1:0] protect,readable;logic [63:0] events;
  longint unsigned rb,wb;int tick,accepts[2],retired[2],peak,dual,ars;
  localparam int SRC0='h101ff0-(V==32?16:0),SRC1='h20aff0-(V==32?16:0),BASE='h20000;
  string name;bit bg,shared_sr,invalid,late,xfail,remote_seg;
  ddr4_dual_channel #(.M(M)) dram(.clk,.rst_n(rst),.req(tx),.rsp(rx),.inject_unknown('0),
    .poison,.poison_addr(64'(SRC1&~31)),.poison_b(1'b0),.rbytes(rb),.wbytes(wb));
  for(genvar p=0;p<M;p++)begin
    assign tx[p]='{arv[p],rr[p],awv[p],wv[p],br[p],ar[p],aw[p],w[p]};
    assign {arr[p],rv[p],awr[p],wr[p],bv[p],r[p],b[p]}=rx[p];
  end
  rd_req_t unused_req[ni(M)];for(genvar c=0;c<ni(M);c++)assign unused_req[c]='0;
  lpu_miu_dma_planes #(.M(M),.T(T),.F(F),.ROWS(lpu_pkg::bank_rows_for_tiles(T)),.ARM(ARM)) dut(
    .clk_i(clk),.rst_ni(rst),.awvalid(ctl.av),.wvalid(ctl.wv),.bready(1'b1),.arvalid(ctl.rv),.rready(1'b1),
    .awaddr(ctl.wa),.araddr(ctl.ra),.wdata(ctl.data),.wstrb(4'hf),.awready(ctl_r.ar),.wready(ctl_r.wr),
    .bvalid(ctl_r.bv),.arready(ctl_r.rar),.rvalid(ctl_r.rv),.bresp(ctl_r.b),.rresp(ctl_r.r),.rdata(ctl_r.data),
    .marv(arv),.mrr(rr),.mawv(awv),.mwv(wv),.mbr(br),.isolated(iso),.marr(arr),.mrv(rv),.mawr(awr),.mwr(wr),.mbv(bv),
    .mar(ar),.maw(aw),.mw(w),.mr(r),.mb(b),.consume('0),.i_completed('0),.i_failed('0),.i_signals('0),.i_av('0),.i_a(unused_req),.i_rr('0),.i_pending_bytes('0),.i_wait(1'b0),
    .mem_req(mv),.mem_write(mw),.mem_bank(bank),.mem_stream(stream),.mem_row(row),.mem_data(data),
    .mem_q('0),.mem_err('0),.mem_ready(mr),.mem_ret(ret),.weight_wave,
    .p_ready(1'b0),.p_rvalid(1'b0),.p_r('0),.p_done('0),.p_error('0),
    .inflight('0),.external_claim('0),.protect,.readable,.weight_enabled(1'b1),.q_enabled(1'b0),.qfb('0),.first_fault('0),.start_ready(1'b0),.prog_running(1'b0),.prog_done(1'b0),.prog_quiet(1'b1),.event_status(events));
  function automatic byte pat(int s,int n);return 8'(31*s+7*n+(n>>4));endfunction
  // Fixed delayed native acknowledgements; hold bank 4 to let the younger
  // context finish first. Never inject fabricated DDR data or a page event.
  for(genvar j=0;j<NW;j++)begin
    logic [6:0] pipe;assign mr[j]=(!stall||bank[j]!=4)&&(tick%T==0);
    assign ret[j]=pipe[6];
    always @(posedge clk)if(!rst)pipe<=0;else pipe<={pipe[5:0],mv[j]&&mr[j]};
  end
  always @(posedge clk)if(!rst)begin
    tick=0;peak=0;dual=0;ars=0;
    for(int s=0;s<2;s++)begin accepts[s]=0;retired[s]=0;end
  end else begin
    int n;n=$countones(weight_wave);if(n>peak)peak=n;
    if(dut.g_mover[0].loads.rf&&dut.g_mover[0].loads.got==2)dual++;
    for(int p=0;p<M;p++)if(arv[p]&&arr[p]&&ar[p].id[7:6]==DATA)ars++;
    for(int j=0;j<NW;j++)begin
      int s;s=bank[j]==5;
      if(mv[j]&&mr[j])begin
        if(!weight_wave[j]||!mw[j]||(j>=waves(M))!=(remote_seg&&s==1)||bank[j]!=4+s||stream[j]!=(shared_sr?30:30+s)||
           row[j]!=11+s*80+accepts[s]||accepts[s]>=N||!protect[(j>=waves(M)?2*F:0)+bank[j]])
          $fatal(1,"wrong native address/grant j=%0d bank=%0d stream=%0d row=%0d",j,bank[j],stream[j],row[j]);
        for(int k=0;k<V;k++)if(data[j][k*8+:8]!==pat(s,accepts[s]*V+k))$fatal(1,"payload bank=%0d row=%0d byte=%0d",bank[j],row[j],k);
        accepts[s]++;
      end
      if(ret[j])retired[s]++;
    end
    if((readable[4]&&(retired[0]!=N||(!bg&&retired[1]!=N)))||(readable[5]&&retired[1]!=N))
      $fatal(1,"early page publication");
    tick<=tick+1;if(tick>6000)$fatal(1,"timeout %s state=%0d retired=%0d/%0d",name,dut.weight.state,retired[0],retired[1]);
  end
  task automatic csr(input int a,v);
    @(negedge clk);ctl.wa=a;ctl.av=1;do @(posedge clk);while(!ctl_r.ar);
    @(negedge clk);ctl.av=0;ctl.wv=1;ctl.data=v;do @(posedge clk);while(!ctl_r.wr);
    @(negedge clk);ctl.wv=0;do @(posedge clk);while(!ctl_r.bv);if(ctl_r.b!==0)$fatal(1,"CSR write %h",a);
  endtask
  task automatic readcsr(input int a,output int n);
    @(negedge clk);ctl.rv=1;ctl.ra=a;do @(posedge clk);while(!ctl_r.rar);
    @(negedge clk);ctl.rv=0;do @(posedge clk);while(!ctl_r.rv);n=ctl_r.data;if(ctl_r.r!==0)$fatal;
  endtask
  task automatic post_desc(input int n,input d_desc_t d);
    for(int j=0;j<64;j++)dram.put(BASE+64*n+j,d[8*j+:8]);
  endtask
  initial begin
    int cq,err,goal;d_desc_t d;
    if(!$value$plusargs("CASE=%s",name))$fatal;
    bg=(name=="BG_PAR"||name=="BG_EXPIRE");shared_sr=name=="EXP_SERIAL";invalid=name=="EXP_BAD";
    late=name=="BG_EXPIRE";xfail=name=="EXP_RERR";remote_seg=name=="EXP_CROSS";poison=xfail;
    if(!(bg||shared_sr||invalid||xfail||remote_seg||name=="EXP_PAR")||(ARM&&!bg))$fatal(1,"unknown case");
    ctl='0;repeat(5)@(negedge clk);rst=1;
    csr('h2000,BASE);csr('h2004,0);csr('h2008,3);
    csr('h2800,7);csr('h2808,1);csr('h2840,bg||remote_seg?16:48);csr('h2860,32);
    if(remote_seg)csr('h2840+4*((2*F+5)/32),32'b1<<((2*F+5)%32));
    csr('h2828,0);csr('h2830,5000);
    for(int s=0;s<2;s++)for(int j=0;j<V*N;j++)dram.put((s?SRC1:SRC0)+j,pat(s,j));
    d='0;d.ext[63:0]=7;d.ext[127:64]=11;d.signal_id='ha0;
    if(bg)begin
      for(int s=0;s<2;s++)begin
        d.opcode=BG_WEIGHT_LOAD;d.addr=s?SRC1:SRC0;d.row=11+s*80;d.bank=4+s;d.stream=30+s;d.row_step=1;
        d.count=N;d.stride=V;d.mask_idx=s;d.lease=s;d.ext[255:192]=late&&!s?600:5000;
        d.signal_id='ha0+s;post_desc(s,d);
      end
    end else begin
      csr('h2838,(2<<11)|1);csr('h283c,1);csr('h2880,0);csr('h2880,2);
      for(int s=0;s<2;s++)begin
        csr('h2880,s?SRC1:SRC0);csr('h2880,0);csr('h2880,N);csr('h2880,remote_seg&&s==1);
        csr('h2880,2);csr('h2880,s);csr('h2880,invalid&&s?32768:11+s*80);csr('h2880,shared_sr?30:30+s);
      end
      d.opcode=EXPERT_LOAD;d.ext[170:139]=32'hc0000000;post_desc(0,d);
    end
    stall=!(invalid||shared_sr||xfail);goal=bg?2:1;csr('h2010,goal);
    if(stall&&!late)begin
      while(retired[1]!=N)@(negedge clk);
      readcsr('h2014,cq);
      if(cq!==0||events[33:32]!==0||readable!==0||retired[0]!=0||peak<2)$fatal(1,"younger bypassed head or no overlap");
      @(negedge clk);stall=0;
    end
    do readcsr('h2014,cq);while(cq!=goal);
    readcsr('h2018,err);
    if(iso!==0||err!=int'(invalid||late||xfail))$fatal(1,"CQ error %0d iso %h",err,iso);
    if(invalid)begin if(ars||(|readable)||events[32])$fatal(1,"bad tail issued data");end
    else if(late)begin if(retired[0]||retired[1]!=N||events[33:32]!==2'b10||readable[5:4]!==2'b10)$fatal(1,"expiry spillover");end
    else if(xfail)begin if(!ars||(|readable)||events[32]||(|dut.xlive)||!dut.weight.tainted[0])$fatal(1,"failed page escaped drain");end
    else if(retired[0]!=N||retired[1]!=N||!readable[4]||!readable[(remote_seg?2*F:0)+5]||!events[32]||(bg&&!events[33])||
      (T==2&&dual==0)||(shared_sr&&peak!=1))$fatal(1,"incomplete page or credit");
    $display("PASS weight case=%s M=%0d T=%0d ARM=%0d peak=%0d AR=%0d paired_R=%0d retired=%0d/%0d CQ=%0d err=%0d",
      name,M,T,ARM,peak,ars,dual,retired[0],retired[1],cq,err);$finish;
  end
endmodule
