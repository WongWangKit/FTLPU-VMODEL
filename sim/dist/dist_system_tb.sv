// Product pins only. A second instance is a separate product, not a decoded port.
module dist_system_tb #(parameter int T=4, PAIR=0, ARM=0);
  wire [PAIR:0] finished;
  wire [3:0] valid[PAIR+1],ready[PAIR+1];
  wire [3:0][T*64-1:0] data[PAIR+1];
  for(genvar i=0;i<=PAIR;i++)begin:g_node
    localparam int J=PAIR-i;
    dist_node #(.T(T),.ID(i),.REMOTE(J),.ARM(ARM)) node(.finish_o(finished[i]),
      .txv(valid[i]),.txd(data[i]),.txr({ready[J][1:0],ready[J][3:2]}),
      .rxv({valid[J][1:0],valid[J][3:2]}),.rxd({data[J][1:0],data[J][3:2]}),.rxr(ready[i]));
  end
  initial begin
    wait(&finished);$display("PASS DIST_SYSTEM T=%0d tops=%0d",T,PAIR+1);$finish;
  end
endmodule

module dist_node import lpu_dma_abi_pkg::*,lpu_dma_topology_pkg::*; #(
  parameter int T=4,ID=0,REMOTE=0,ARM=0,localparam int V=8*T,RB=$clog2(lpu_pkg::bank_rows_for_tiles(T))
)(
  output bit finish_o,output wire [3:0] txv,rxr,output wire [3:0][T*64-1:0] txd,
  input wire [3:0] txr,rxv,input wire [3:0][T*64-1:0] rxd
);
  bit clk,rst,go;
  // Every observer sees the same one-based physical stamp, independent of active-region ordering.
  int cycle=1;
  wire [3:0] credit,iv,ir;
  bit [1:0] held;
  // Retain old pair checks at product pins and the local commit boundary.
  // D-DMA also writes these banks earlier: start counting at RX handshake.
  bit [1:0] rx_seen;
  bit [T-1:0] rx_written[2];
  bit [1:0][T*64-1:0] held_data;
  int stalled[2],accepted[2],sent_cq[2],credited[2],tail_commit[2],received_cq[2];
  wire [2*T-1:0] peer_commit=dut.gen_hemisphere[1].u_half.u_mem_subsystem.normal_write_committed[2*T-1:0];
  always @(posedge clk)for(int p=0;p<2;p++)begin
    if(!rst)begin
      rx_seen[p]=0;rx_written[p]='0;
      held[p]=0;stalled[p]=0;accepted[p]=0;sent_cq[p]=0;
      credited[p]=0;tail_commit[p]=0;received_cq[p]=0;
    end else begin
      if(held[p] && (txv[p]!==1 || txd[p]!==held_data[p]))
        $fatal(1,"TX lane %d changed during backpressure",4+p);
      held[p]=txv[p]&&!txr[p];
      if(held[p])begin held_data[p]=txd[p];stalled[p]++;end
      if(txv[p]&&txr[p])begin
        if(accepted[p] || txd[p] !== (T*64)'(pattern(p,ID)))$fatal(1,"duplicate TX or bad bytes");
        accepted[p]=cycle;
      end
      if(dut.completed[20+p])begin
        if(sent_cq[p] || !accepted[p] || cycle<=accepted[p])$fatal(1,"TX completion order");
        sent_cq[p]=cycle;
      end
      if(credit[2+p])begin
        if(!rx_seen[p] || credited[p])$fatal(1,"credit without unique prior RX");
        credited[p]=cycle;
      end
      if(rxv[2+p]&&rxr[2+p])begin
        if(rx_seen[p] || rxd[2+p] !== (T*64)'(pattern(p,REMOTE)))$fatal(1,"duplicate RX or bad bytes");
        rx_seen[p]=1;
      end
      if(rx_seen[p])for(int k=0;k<T;k++)if(peer_commit[p*T+k])begin
        if(!credited[p] || rx_written[p][k] || (k>0 && !rx_written[p][k-1]))
          $fatal(1,"missing credit or duplicate/out-of-order tile %0d",k);
        rx_written[p][k]=1;
        if(k==T-1)tail_commit[p]=cycle;
      end
      if(dut.completed[22+p])begin
        if(received_cq[p] || rx_written[p]!=='1 || cycle<=tail_commit[p])
          $fatal(1,"RX completion before all committed tiles");
        received_cq[p]=cycle;
      end
    end
  end
  bit phase_bad,chain_active,chain_error;
  int c0,c1,cwait,nerr,nar,cbegin,c_accept,commit0,commit1;
  wire [415:0] real_commit=dut.gen_hemisphere[0].u_half.u_mem_subsystem.normal_write_committed;
  always #1 clk=!clk;
  lite_in_t ci;
  lite_out_t co;
  mc_in_t di[16];
  mc_out_t do_[16];
  window_t win[2];
  bit [1:0] wv;
  wire [1:0] wr,nf;
  bit [4:0] pv;
  bit [4:0][2:0] pl;
  bit [4:0][255:0] pd;
  wire [4:0] pr;
  wire [63:0] ev;
  wire [19:0] iso;
  ax_t ia[4];r_t iq[4];
  bit [3:0] rv;
  wire [2:0] tv,tr;
  rd_req_t ta[3];rd_rsp_t tq[3];
  bit [2:0] tvalid;
  wire run;
  wire [3:0] iw;
  wire [3:0][16:0] iaddr;
  wire [3:0][255:0] iwords;
  localparam int CELLS=2*T*32;
  bit probe,inject,traffic,recovering;
  int failures;
  bit [CELLS-1:0] transit;
  int traversals;
  // From accepted vectors alone, reconstruct every cell and every expected
  // destructive read of the native SRF, independently of the DUT flight FIFO.
  for(genvar h=0;h<2;h++)begin:g_paths
    wire [32*T*32-1:0] live=dut.gen_hemisphere[h].u_half.u_mem_subsystem.sr_valid;
    wire [14*64*T-1:0] consumed=dut.gen_hemisphere[h].u_half.u_mem_subsystem.u_native_mem.mem_boundary_consume_o;
    wire [104*T-1:0] committed=dut.gen_hemisphere[h].u_half.u_mem_subsystem.normal_write_committed;
    wire [T*32-1:0] edge_in=dut.vxm_to_mem_east_valid[h*T*32+:T*32];
    wire native_req_t [19:0] req=dut.native_req[h];
    wire native_rsp_t [19:0] rsp=dut.native_rsp[h];
    bit [32*T*32-1:0] expect_live[64];
    bit [14*64*T-1:0] expect_consume[64];
    bit [104*T-1:0] expect_commit[64];
    bit [19:0][1:0] expect_ret[64];
    int tick,launched,returned,checked,overlap;
    always @(posedge clk)if(traffic)begin
      int ix;
      ix=tick%64;
      if(live!==expect_live[ix] || consumed!==expect_consume[ix] || committed!==expect_commit[ix])
        $fatal(1,"cell h=%0d tick=%0d got_live=%h ref=%h consume=%h/%h commit=%h/%h",h,tick,live,expect_live[ix],consumed,expect_consume[ix],committed,expect_commit[ix]);
      checked+=$countones(live);
      if(live[16] && $countones(live)>T)overlap++;
      if(|committed)$display("BANK_COMMIT node=%0d h=%0d c=%0d mask=%h",ID,h,cycle,committed);
      for(int p=0;p<20;p++)begin
        if(rsp[p].ret!==expect_ret[ix][p])$fatal(1,"return mismatch h=%0d p=%0d tick=%0d",h,p,tick);
        returned+=$countones(rsp[p].ret);
        if(req[p].valid&&rsp[p].ready)begin
          int b,d,s,stop;
          b=req[p].bank;d=15-b/8;
          s=p%10<6?24+p%10:p%10<8?12+p%10:22+p%10;
          stop=tick+2+d+(p<10?0:d);
          launched++;
          expect_ret[(stop+T)%64][p][req[p].ctx]=1;
          for(int t=0;t<T;t++)begin
            for(int j=0;j<d;j++)begin
              int when_,col,offset;
              when_=(tick+t+j+(p<10?2:d+3))%64;
              col=p<10?31-j:b/8+1+j;
              offset=(col*T+t)*32+s;
              if(expect_live[when_][offset])$fatal(1,"cell overlap");
              expect_live[when_][offset]=1;
            end
            if(p<10)begin
              expect_consume[(stop-1+t)%64][((b/8+1)*64+32+s)*T+t]=1;
              expect_commit[(stop+t)%64][b*T+t]=1;
            end
          end
        end
      end
      for(int t=0;t<T;t++)if(edge_in[32*t+16])
        for(int j=0;j<16;j++)expect_live[(tick+1+j)%64][(j*T+t)*32+16]=1;
      expect_live[ix]=0;expect_consume[ix]=0;expect_commit[ix]=0;expect_ret[ix]=0;
      tick++;
    end
    always @(negedge traffic)if(rst)begin
      if(!launched||launched!=returned||!overlap)$fatal(1,"incomplete path check %d/%d overlap=%d",returned,launched,overlap);
      $display("PATH_CHECK node=%0d h=%0d vectors=%0d cell_cycles=%0d overlap=%0d",ID,h,launched,checked,overlap);
    end
  end
  logic [CELLS*64-1:0] east,west;
  wire [CELLS-1:0] eo,wo;
  wire [CELLS*64-1:0] ed,wd;
  bit [CELLS-1:0] seen_e,seen_w,cross_e;
  lpu_top #(.T(T),.ENABLE_SOC_ARM_CTRL(ARM),.PRODUCT_PROFILE(1),.ENABLE_PEER(1)) dut(
    .clk_i(clk),.rst_ni(rst),.miu_ctrl_i(ci),.miu_ctrl_o(co),
    .miu_events_o(ev),.miu_isolated_o(iso),
    .d_axi_i(di),.d_axi_o(do_),.i_arvalid_o(iv),.i_arready_i(~rv),.i_ar_o(ia),
    .i_rvalid_i(rv),.i_rready_o(ir),.i_r_i(iq),
    .window_i(win),.window_valid_i(wv),.window_ready_o(wr),.native_fault_o(nf),
    .phase_start_i(go),.generation_i(64'd1),.phase_i(phase_bad?32'd2:32'd1),
    .push_valid_i(pv),.push_lane_i(pl),.push_data_i(pd),.push_ready_o(pr),
    .tcm_req_o(tv),.tcm_rready_o(tr),.tcm_addr_o(ta),.tcm_ready_i(~tvalid),
    .tcm_rvalid_i(tvalid),.tcm_rsp_i(tq),
    .peer_link_drained_i('1),.peer_rx_valid_i(rxv),.peer_rx_ready_o(rxr),.peer_rx_credit_o(credit),
    .peer_tx_valid_o(txv),.peer_tx_ready_i(txr),.peer_rx_data_i(rxd),.peer_tx_data_o(txd),
    .program_running_o(run),.mem_east_edge_data_i(east),.mem_west_edge_data_i(west),
    .mem_east_edge_valid_i({CELLS{inject}}|transit),.mem_west_edge_valid_i({CELLS{inject}}),
    .mem_east_edge_valid_o(eo),.mem_west_edge_valid_o(wo),
    .mem_east_edge_data_o(ed),.mem_west_edge_data_o(wd),
    .miu_iwrite_o(iw),.miu_iwords_o(iwords),.miu_iaddr_o(iaddr),.qctl_sync_valid_i('0),
    .qctl_notify_ready_i('0),.qctl_mem_packet_retired_i('0));
  task automatic csr(int a,int v);
    @(negedge clk);ci.wa=a;ci.data=v;ci.av=1;ci.wv=1;
    @(posedge clk);if(!(co.ar&&co.wr))$fatal(1,"unexpected CSR stall");
    @(negedge clk);ci.av=0;ci.wv=0;
    do @(posedge clk);while(!co.bv);
    if(co.b!==0)$fatal(1,"CSR %h %h error %b",a,v,co.b);
  endtask
  task automatic push(int p,int l,logic [255:0] data);
    @(negedge clk);pv[p]=1;pl[p]=l;pd[p]=data;
    do @(posedge clk);while(!pr[p]);
    @(negedge clk);pv[p]=0;
  endtask
  task automatic window(int p,int b,bit store,bit slot);
    @(negedge clk);
    for(int h=0;h<2;h++)win[h]='{64'd1,32'd1,32'(2*p+slot),32'd0,32'd4000,32'd8,7'(b),4'(p),store,slot};
    wv=3;@(posedge clk);if(wr!==3)$fatal(1,"window admission");
    @(negedge clk);wv=0;
  endtask
  function automatic logic [255:0] pattern(int p,int source=ID);
    logic [255:0] v;
    for(int n=0;n<32;n++)v[8*n+:8]=8'(n*13+17*p+1+source*97);
    return v;
  endfunction
  function automatic d_desc_t desc(int p,bit store,bit replay);
    d_desc_t d;
    d='0;d.hem=p/8;d.stream=fixed_sr(p%8);d.bank=p%8;
    d.row=replay?8:4;d.row_step=1;d.count=32/V;d.stride=V;
    d.addr=4096*(p+1)+(store?512:0)+(replay?512:0);
    d.opcode=store?DIRECT_STORE:DIRECT_LOAD;d.signal_id=8'h80+(store?16:0)+p;
    if(!store&&p==1)d.dep_id=8'h80;
    if(replay)begin d.count=1;d.signal_id=8'hac+p-8;end
    return d;
  endfunction
  task automatic transfer(int p,bit store,bit replay);
    d_desc_t d;
    d=desc(p,store,replay);
    push(1+p/8,p%8,d[255:0]);push(1+p/8,p%8,d[511:256]);
  endtask
  function automatic logic [511:0] image(int p);
    int n;logic [511:0] bits;
    bits='0;bits[27:0]=23;n=99;
    bits[n+:32]=4;n+=32;bits[n+:RB]=p==3?8:4;n+=RB;
    n++;bits[n]=1;n++;bits[n+:32]=p==3?((8<<15)|(1<<8)|(19<<3)):((4<<15)|((8+p)<<3));n+=32;
    bits[n+:32]=1;bits[n+32+:32]=1;bits[n+96+:32]=1;bits[n+128+:32]=1;
    bits[n+192+:2]=1;
    return bits;
  endfunction
  bit [15:0] got_aw,got_w;
  bit [15:0][7:0] bid;
  int checks[16],issues,pcount;
  logic [3:0][3:0] icount;
  wire [3:0] imem_write;
  for(genvar p=0;p<4;p++)begin:g_imem
    assign imem_write[p]=iw[p] && iaddr[p]!=0;
    always @(posedge clk)begin
      if(!rst)icount[p]<=0;
      else if(imem_write[p])begin
        if(iaddr[p]!==3+icount[p] ||
           iwords[p][95:0]!==96'(image(p)>>(96*icount[p])))$fatal(1,"I data node=%0d lane=%0d index=%0d",ID,p,icount[p]);
        $display("MEM_WORD node=%0d lane=%0d index=%0d c=%0d",ID,p,icount[p],cycle);
        icount[p]<=icount[p]+1'b1;
      end
    end
  end
  int fired,seen19,retired_peer;
  localparam logic [95:0] WAIT35={32'd35,32'd7,32'd0};
  bit part;
  d_desc_t tdesc;
  always @(posedge clk)if(rst)begin
    cycle<=cycle+1;
    if(recovering)begin
      failures+=$countones(dut.complete_failed);
      if(|iv||run||ev[62]||ev[53])$fatal(1,"poisoned descriptor took effect");
    end
    if(cycle>4000 || (!phase_bad&&|nf) || |iso || (!chain_error&&dut.qctl_fault_o) || (!chain_error&&!recovering&&(dut.first_fault.valid|| |dut.complete_failed)))
      $fatal(1,"c=%d events=%h native=%b iso=%h first=%h failed=%h qctl=%b",cycle,ev,nf,iso,dut.first_fault,dut.complete_failed,dut.qctl_fault_o);
    if(chain_active)begin
      if(real_commit[T-1])commit0=cycle;
      if(real_commit[2*T-1])commit1=cycle;
      if(dut.take[4])cbegin=cycle;
      if(dut.take[5])c_accept=cycle;
      if(dut.completed[4])c0=cycle;
      if(dut.completed[5])c1=cycle;
      nerr+=$countones(dut.complete_failed);
      if(do_[0].arvalid&&di[0].arready)nar++;
      if(do_[1].arvalid&&di[1].arready)nar++;
      if(dut.qctl_fire[0])begin
        if(chain_error||!ev[1]||!ev[2]||!c0||!c1||!commit0||!commit1||
           commit0>=c0||commit1>=c1||cwait)$fatal(1,"WAIT37 missing retirement, failed, or duplicated");
        cwait=cycle;
      end
    end else if(dut.qctl_fire[0])begin
      if(!ev[0] || !run)$fatal(1,"WAIT released before delivery");
      fired++;$display("WAIT35 node=%0d c=%0d",ID,cycle);
    end
    if(dut.completed[23])begin
      if(pcount!=2)$fatal(1,"premature peer completion");
      retired_peer=cycle;
    end
    if(traffic)for(int k=16;k<CELLS;k+=32)if(eo[k])begin
      if(ed[k*64+:64]!==east[k*64+:64])$fatal(1,"in-flight east cell %d",k);
      traversals++;
    end
    if(probe)begin
      for(int k=0;k<CELLS;k++)begin
        if(wo[k])begin
          if(seen_w[k]||wd[64*k+:64]!==west[64*k+:64])$fatal(1,"bad west cell %d",k);
          seen_w[k]=1;
        end
        if(eo[k])begin
          if(!seen_e[k] && ed[64*k+:64]===east[64*k+:64])seen_e[k]=1;
          else if(!cross_e[k] && ed[64*k+:64]===west[64*(k^(T*32))+:64])cross_e[k]=1;
          else $fatal(1,"bad east cell %d",k);
        end
      end
    end else for(int t=0;t<T;t++)begin
      logic [255:0] want;
      want=pattern(1,REMOTE);
      if(dut.mem_west_edge_valid_o[(T+t)*32+5]!==0)$fatal(1,"W5 clobbered");
      if(dut.mem_west_edge_valid_o[(T+t)*32+19])begin
        if(retired_peer==0||t!=seen19||dut.mem_west_edge_data_o[((T+t)*32+19)*64+:64]!==want[64*t+:64])
          $fatal(1,"W19 data/order t=%0d",t);
        seen19++;$display("W19 node=%0d t=%0d c=%0d",ID,t,cycle);
      end
    end
    if(!chain_active&&dut.take[5]&&!ev[0])$fatal(1,"early D1");
    if(dut.dep_fault)$fatal(1,"dependency fault");
    if(|credit)begin pcount+=$countones(credit);$display("RX_CREDIT node=%0d c=%0d mask=%h",ID,cycle,credit);end
    if(|(txr&txv))$display("TX_ACCEPT node=%0d c=%0d mask=%h",ID,cycle,txr&txv);
    if(|dut.completed)$display("CQ node=%0d c=%0d mask=%h",ID,cycle,dut.completed);
    if(|dut.local_mem_issue_valid)begin
      issues+=$countones(dut.local_mem_issue_valid);
      $display("CONSUMER node=%0d c=%0d mask=%h",ID,cycle,dut.local_mem_issue_valid);
    end
    if(tv[1]&&!tvalid[1])begin
      if(ta[1].addr!==64'h10000||ta[1].len!=1)$fatal(1,"ring");
      tvalid[1]<=1;tq[1]<='{tdesc[255:0],2'd0,1'b0};part<=0;
    end else if(tvalid[1]&&tr[1])begin
      if(!part)begin tq[1]<='{tdesc[511:256],2'd0,1'b1};part<=1;end
      else tvalid[1]<=0;
    end
    for(int p=0;p<4;p++)begin
      if(iv[p]&&!rv[p])begin
        if(p==0 && ia[p].addr==65536 && ia[p].len==0)begin
          rv[p]<=1;iq[p]<='{256'(chain_active?{32'd37,32'd7,32'd0}:WAIT35),8'd0,2'd0,1'b1};
        end else begin
        if(ia[p].len!=1||ia[p].addr!=4096*(p+1)||ia[p].id!=0)$fatal(1,"I address");
        rv[p]<=1;iq[p]<='{256'(image(p)),8'd0,2'd0,1'b0};
        end
      end else if(rv[p]&&ir[p])begin
        if(!iq[p].last)iq[p]<='{256'(image(p)>>256),8'd0,2'd0,1'b1};
        else rv[p]<=0;
      end
    end
    for(int p=0;p<16;p++)begin
      if(do_[p].arvalid&&di[p].arready)begin
        if(do_[p].ar.len!=0||do_[p].ar.addr!=4096*(p+1))$fatal(1,"read range");
        di[p].rvalid<=1;di[p].r<='{pattern(p),do_[p].ar.id,(chain_error&&p==0)?2'd2:2'd0,1'b1};
      end else if(di[p].rvalid&&do_[p].rready)di[p].rvalid<=0;
      di[p].awready<=cycle%5!=1;di[p].wready<=cycle%3!=2;
      if(do_[p].awvalid&&di[p].awready)begin
        if(do_[p].aw.len!=0||do_[p].aw.addr!=4096*(p+1)+512*(1+checks[p]))$fatal(1,"write range");
        got_aw[p]<=1;bid[p]<=do_[p].aw.id;
      end
      if(do_[p].wvalid&&di[p].wready)begin
        logic [255:0] expected;
        expected=checks[p]==0?pattern(p):pattern(p-8,REMOTE);
        if(!do_[p].w.last || do_[p].w.strb!==(checks[p]==0?'1:(32'hffffffff>>(32-V))))$fatal(1,"strobe");
        for(int k=0;k<32;k++)if(do_[p].w.strb[k]&&do_[p].w.data[8*k+:8]!==expected[8*k+:8])
          $fatal(1,"p=%0d byte=%0d data=%h want=%h",p,k,do_[p].w.data,expected);
        got_w[p]<=1;
      end
      if(got_aw[p]&&got_w[p])begin
        checks[p]++;got_aw[p]<=0;got_w[p]<=0;
        di[p].bvalid<=1;di[p].b<='{bid[p],2'd0};
      end else if(di[p].bvalid&&do_[p].bready)di[p].bvalid<=0;
    end
  end
  // Use the same physical DUT for independent, serialized and failing
  // schedules. Reset only after the preceding external responses drained.
  task automatic chain(bit serial_path,inject_fault);
    d_desc_t a,b;
    i_desc_t ctrl;
    @(negedge clk);rst=0;chain_active=1;chain_error=inject_fault;
    repeat(6)@(negedge clk);
    c0=0;c1=0;cwait=0;nar=0;nerr=0;cbegin=0;c_accept=0;commit0=0;commit1=0;
    rst=1;
    window(0,0,0,0);window(1,1,0,0);
    @(negedge clk);go=1;@(negedge clk);go=0;
    if(serial_path)csr('h4214,'h0104);
    csr('h4168,1);csr('h4120,1);csr('h4150,1<<17);csr('h4164,1);
    csr('h4100,1);csr('h4128,37);csr('h4170,'h0205);
    ctrl='0;ctrl.opcode=8'h10;ctrl.kind=9;ctrl.words=1;ctrl.bytes=12;
    ctrl.addr=65536;ctrl.signal_id=8'hb0;
    push(0,0,ctrl);wait(ev[48]);csr('h4168,0);csr('h4168,2);
    a=desc(0,0,0);a.signal_id='h81;
    b=desc(1,0,0);b.dep_id=serial_path?'h81:0;b.signal_id='h82;
    push(1,0,a[255:0]);push(1,0,a[511:256]);push(1,1,b[255:0]);push(1,1,b[511:256]);
    repeat(150)@(negedge clk);
    if(!c0||!c1||!cbegin||!c_accept||(serial_path&&c_accept<=c0))$fatal(1,"chain order");
    if(inject_fault)begin
      if(nerr!=2||nar!=1||!dut.qctl_fault_o||ev[2:1]!=0||cwait||commit0||commit1)
        $fatal(1,"chain poison leaked nerr=%d nar=%d",nerr,nar);
    end else if(nerr||nar!=2||!cwait)$fatal(1,"lost WAIT37");
    $display("CHAIN node=%0d serial=%b error=%b begin=%0d last0=%0d cq0=%0d admit1=%0d last1=%0d cq1=%0d wait37=%0d elapsed=%0d",
      ID,serial_path,inject_fault,cbegin,commit0,c0,c_accept,commit1,c1,cwait,cwait?cwait-cbegin:0);
  endtask
  initial begin
    ci='0;ci.rr=1;ci.br=1;ci.strb=15;tdesc=desc(0,0,0);
    for(int i=0;i<16;i++)begin di[i]='0;di[i].arready=1;end
    repeat(8)@(negedge clk);rst=1;
    // Poison drains even when the next descriptor depends on a notification
    // that failed work will never produce. Clear and load the valid program.
    recovering=1;
    begin
      i_desc_t bad_i;
      bad_i='0;bad_i.hem=1;bad_i.opcode=8'hff;
      push(0,3,bad_i);
      wait(dut.first_fault.valid);
      bad_i.opcode=END_PROGRAM;bad_i.dep_id=8'hb6;bad_i.signal_id=8'hb5;
      push(0,2,bad_i);
      repeat(16)@(negedge clk);
      if(failures!=2 || !dut.prog_quiet)$fatal(1,"poisoned WAIT did not drain, failed=%0d",failures);
      csr('h20,2);repeat(3)@(negedge clk);
      if(dut.first_fault.valid)$fatal(1,"clear did not release");
      $display("POISON_CHECK node=%0d failed=%0d",ID,failures);
    end
    recovering=0;
    // Native traffic must retain every physical stream in both directions.
    for(int k=0;k<CELLS;k++)begin
      east[k*64+:64]={32'h11110000,32'(k)};
      west[k*64+:64]={32'hbbbb0000,32'(k)};
    end
    probe=1;inject=1;@(negedge clk);inject=0;
    repeat(96)@(negedge clk);
    if(!(&seen_e && &seen_w && &cross_e))$fatal(1,"SR probe node=%0d E=%h W=%h cross=%h",ID,seen_e,seen_w,cross_e);
    $display("SR_CHECK node=%0d E=%0d W=%0d cross=%0d",ID,$countones(seen_e),$countones(seen_w),$countones(cross_e));
    probe=0;
    for(int i=0;i<10;i++)begin window(i,i%8,0,0);window(i,i%8,1,0);end
    @(negedge clk);go=1;@(negedge clk);go=0;
    // One early, statically directed completion from D0 to queue 0.
    csr('h4214,4); // D0 signal 0 -> D1 first Load
    csr('h4168,1);csr('h4120,1);csr('h4150,1<<17);csr('h4164,1);
    csr('h4100,1);csr('h4128,35);csr('h4170,4);
    begin
      i_desc_t ctrl;
      ctrl='0;ctrl.opcode=8'h10;ctrl.kind=9;ctrl.words=1;ctrl.bytes=12;
      ctrl.addr=65536;ctrl.signal_id=8'hb0;
      push(0,0,ctrl);wait(ev[48]);csr('h4168,0);
    end
    traffic=1;
    csr('h2000,'h10000);csr('h2008,3);csr('h2010,1);
    for(int p=1;p<16;p++)transfer(p,0,0);
    for(int k=16;k<CELLS;k+=32)transit[k]=1;
    repeat(8)@(negedge clk);transit=0;
    wait(&ev[15:0]);
    for(int p=0;p<16;p++)transfer(p,1,0);
    wait(&ev[31:16]);
    for(int p=0;p<2;p++)begin
      p_desc_t d;
      d='0;d.opcode=PEER_SEND;d.bank=p;d.stream=30+p;d.lane=4+p;d.row=4;d.count=1;d.signal_id=8'ha0+p;
      push(3,p,d);
    end
    // Even the slower second Store must reach TX valid before the receiver posts.
    repeat(97+ID*7)@(posedge clk);
    for(int p=0;p<2;p++)begin
      p_desc_t d;
      d='0;d.opcode=PEER_RECV;d.hem=1;d.bank=p;d.stream=30+p;d.lane=4+p;d.row=8;d.count=1;d.signal_id=8'ha2+p;
      push(4,p,d);
    end
    wait(&ev[35:32]);
    transfer(8,1,1);transfer(9,1,1);wait(&ev[45:44]);
    for(int p=0;p<16;p++)if(checks[p]!=(p inside {8,9}?2:1))$fatal(1,"store count");
    if(pcount!=2)$fatal(1,"credit");
    @(negedge clk);traffic=0;
    if(traversals!=8*2*T)$fatal(1,"native traffic %d",traversals);
    for(int p=0;p<4;p++)begin
      i_desc_t d;
      d='0;d.opcode=LOAD_IMEM;d.queue_id=p%2;d.hem=p/2;d.addr=4096*(p+1);
      d.base=3;d.words=4;d.bytes=48;push(0,p,d);
      d='0;d.opcode=END_PROGRAM;d.hem=p/2;push(0,p,d);
    end
    wait(ev[62]);csr('h20,1);wait(ev[63]);
    for(int p=0;p<4;p++)if(icount[p]!=4)$fatal(1,"I count node=%0d lane=%0d counts=%h",ID,p,icount);
    if(seen19!=T||fired!=1)$fatal(1,"W19/WAIT missing %0d/%0d",seen19,fired);
    for(int p=0;p<2;p++)begin
      $display("LINK node=%0d lane=%0d blocked=%0d handshake=%0d tx_cq=%0d local_rx_credit=%0d last_tile=%0d rx_cq=%0d",
        ID,4+p,stalled[p],accepted[p],sent_cq[p],credited[p],tail_commit[p],received_cq[p]);
      if(!stalled[p] || !accepted[p] || sent_cq[p]<=accepted[p] ||
         !credited[p] || tail_commit[p]<=credited[p] || received_cq[p]<=tail_commit[p])
        $fatal(1,"late peer/commit ordering node=%d lane=%d",ID,4+p);
    end
    if(issues!=4)$fatal(1,"consumer count %d",issues);
    $display("CHECK node=%0d c=%0d D=16 stores=18 peer=2 I=4 issue=%0d",ID,cycle,issues);
    chain(0,0);chain(1,0);chain(1,1);
    // East alone has an outstanding reservation; west must not advance.
    rst=0;chain_active=0;chain_error=0;
    repeat(6)@(negedge clk);rst=1;
    @(negedge clk);go=1;@(negedge clk);go=0;
    win[0]='{64'd1,32'd1,32'd1,32'd0,32'd300,32'd4,7'd4,4'd0,1'b0,1'b0};
    wv=1;@(posedge clk);if(!wr[0])$fatal(1,"east config");
    @(negedge clk);wv=0;repeat(7)@(negedge clk);
    if(dut.phase_ready!==2'b10)$fatal(1,"one-side phase setup");
    phase_bad=1;go=1;@(negedge clk);go=0;
    if(nf!==3||dut.gen_hemisphere[0].u_half.u_mem_subsystem.u_native_transport.phase_q!=1||
       dut.gen_hemisphere[1].u_half.u_mem_subsystem.u_native_transport.phase_q!=1)$fatal(1,"split phase");
    $display("REJECT_PHASE node=%0d east_only_busy simultaneous_fault=%h",ID,nf);
    finish_o=1;
  end
endmodule
