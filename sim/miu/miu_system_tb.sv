`timescale 1ns/1ps
module miu_system_tb import lpu_miu_cfg_pkg::*; #(parameter int M=6,T=4,parameter bit ARM=0,parameter int NODE=-1,HOL_VARIANT=-1)(
    input wire link_v,link_r,input wire [T*64-1:0] link_d,
    output wire out_v,out_r,output wire [T*64-1:0] out_d,output bit node_done);
  localparam int NI=ni(M),V=T*8,F=lpu_pkg::mem_slices_per_side_for_tiles(T);
  import lpu_program_load_pkg::*;
  localparam int IL=NI/2;
  function automatic bit wide_lane(int c);return IL==1?c%2:(T==4&&c%2);endfunction
  function automatic int bank_id(int c);return 2*F-2+c%IL;endfunction
  function automatic int mx_id(int c);return c%IL;endfunction
  // Constant-evaluated by static_check as well as VCS. Cover high bits and
  // pathological digit patterns, not just the first stripe of an AXI burst.
  function automatic bit check_mod();
    logic [63:0] x; x=64'hfac0ffee_deadbeef;
    for(int n=0;n<256;n++)begin
      for(int k=1;k<=8;k++)if(folded_mod(x,k)!=x%k||folded_mod(~x,k)!=(~x)%k)return 0;
      x={x[62:0],x[63]^x[62]^x[60]^x[59]};if(n==127)x='1;
    end
    return 1;
  endfunction
  localparam bit MOD_OK=check_mod();
  initial if(!MOD_OK)$fatal(1,"folded routing differs from mathematical remainder");
  bit clk,rst;always #1 clk=~clk;
  logic [2*T*32-1:0] operands;
  lite_in_t ctl;lite_out_t cr;mc_in_t rx[M];mc_out_t tx[M];
  logic [M-1:0] inj,iso;logic poison,poison_b;logic [63:0] poison_addr,ev;
  logic [1:0][2*F-1:0] banks;logic [1:0][31:0] streams;
  logic [NI-1:0] cmd,iv,ir,ifail;
  logic [NI-1:0][1:0] count,slotfault;logic [NI-1:0][16:0] ia;
  logic [NI-1:0][255:0] words;i_desc_t meta[NI];
  longint unsigned rb,wb;int cycle;string testname;
  bit peer_test,tcm_valid;rd_req_t taddr;rd_rsp_t trsp;logic treq,take;
  p_desc_t tcm[2][16];logic peer_rxr,peer_txv,peer_credit;logic [V*8-1:0] peer_out,peer_in;
  int received,sent,tcm_read,credits;
  function automatic logic [V*8-1:0] peer_pattern(int k);
    logic [V*8-1:0] v;for(int j=0;j<V;j++)v[8*j+:8]=8'(37*k+j+19);return v;
  endfunction
  assign peer_in=NODE<0?peer_pattern(received):link_d;
  assign out_d=peer_out;assign out_v=peer_txv;assign out_r=peer_rxr;
  always @(posedge clk)if(rst)begin
    if(treq&&!tcm_valid)begin
      int h;h=int'(taddr.addr[12]);
      if(taddr.len!=0||taddr.addr[63:13]!=('h80000>>13)||taddr.addr[11:9]!=0||taddr.addr[4:0]!=0)
        $fatal(1,"P-ring fetched bad local TCM address %h",taddr.addr);
      tcm_valid<=1;trsp<='{data:tcm[h][taddr.addr[8:5]],resp:0,last:1};tcm_read++;
    end else if(tcm_valid&&take)tcm_valid<=0;
    if(peer_test&&peer_rxr&&received<3)received<=received+1;
    if(peer_credit)credits<=credits+1;
    if(peer_txv&&(NODE<0?cycle%5!=0:link_r))begin
      if(NODE<0&&peer_out!==peer_pattern(sent))$fatal(1,"P SEND mismatch row=%0d",sent);
      sent<=sent+1;
    end
  end
  ddr4_dual_channel #(.M(M)) dram(.clk,.rst_n(rst),.req(tx),.rsp(rx),.inject_unknown(inj),
    .poison,.poison_b,.poison_addr,.rbytes(rb),.wbytes(wb));
  bit lut_cfg,lut_wr,preload_param_stream;
  bit lut_zero_entry,lut_program;
  logic [2*T*32-1:0] sx_e,sx_w;
  logic [2*T*2048-1:0] sx_ed,sx_wd;
  always_comb begin
    sx_e='0;sx_w='0;sx_ed='0;sx_wd='0;
    if((preload_param_stream||(dut.program_running_o&&dut.schedule_cycle<65))&&(testname inside {"FU_LOCAL","FU_LUT_COLLISION"}))for(int t=0;t<T;t++)for(int p=0;p<2;p++)begin
      sx_e[32*t+4+p]=1;sx_w[32*t+2+p]=1;
      for(int b=0;b<8;b++)sx_ed[2048*t+64*(4+p)+8*b+:8]=8'(17*t+3*b+71*p);
      sx_wd[2048*t+64*(2+p)+:64]=64'(321+13*t+p);
    end
  end
  lpu_top #(.T(T),.PRODUCT_PROFILE(1),.ENABLE_PEER(1),.MIU_AXI_PORTS(M),.ENABLE_SOC_ARM_CTRL(ARM)) dut(
    .lut_config_valid_i(lut_cfg),.lut_config_bank_i(2'd1),.lut_config_input_min_i(16'h3800),
    .lut_config_segment_width_i(16'h3c00),.lut_write_valid_i(lut_wr),.lut_write_bank_i(2'd1),
    .lut_write_address_i(lut_zero_entry?6'd0:6'd17),.lut_write_k_i(lut_zero_entry?16'h0:16'h4123),.lut_write_b_i(lut_zero_entry?16'h4000:16'h3456),.lut_write_log_i('0),
    .clk_i(clk),.rst_ni(rst),.miu_ctrl_i(ctl),.miu_ctrl_o(cr),.miu_axi_i(rx),.miu_axi_o(tx),
    .miu_bank_lease_i(banks),.miu_sr_lease_i(streams),.miu_isolated_o(iso),.miu_events_o(ev),
    .miu_icmd_o(cmd),.miu_iwrite_o(iv),.miu_ifail_o(ifail),.miu_imeta_o(meta),
    .miu_iaddr_o(ia),.miu_icount_o(count),.miu_iwords_o(words),
    .miu_p_req_o(treq),.miu_p_addr_o(taddr),.miu_p_ready_i(!tcm_valid),.miu_p_rvalid_i(tcm_valid),
    .miu_p_rsp_i(trsp),.miu_p_rready_o(take),.peer_link_drained_i(!peer_txv&&!peer_rxr),
    .peer_rx_valid_i(NODE<0?(peer_test&&received<3):link_v),.peer_rx_ready_o(peer_rxr),.peer_rx_credit_o(peer_credit),
    .peer_rx_data_i(peer_in),.peer_tx_ready_i(NODE<0?cycle%5!=0:link_r),.peer_tx_valid_o(peer_txv),.peer_tx_data_o(peer_out),
    .qctl_sync_valid_i('0),.qctl_notify_ready_i('1),.qctl_mem_packet_retired_i('0),
    .mem_east_edge_valid_i(operands|sx_e),.mem_west_edge_valid_i(sx_w),.mem_east_edge_data_i(sx_ed),.mem_west_edge_data_i(sx_wd));
  // Observe the instruction that actually enters the bank / the native parameter-load queue.
  localparam int NCX=96,INTERVAL=48,BK=2*F-1,RBITS=$clog2(lpu_pkg::bank_rows_for_tiles(T));
  int launches[NI]='{default:0},flip_count[NI]='{default:0},flip_at[NI]='{default:0},image_bytes[NI];
  always_comb begin operands=0;
    for(int j=0;j<2*T;j++)operands[32*j+1+:3]={3{(preload_param_stream || (dut.program_running_o && dut.schedule_cycle<NCX*INTERVAL)) && (testname inside {"W1","W3","W5","W5_REF"})}};
  end
  for(genvar c=0;c<NI;c++)begin:g_observe
    localparam H=c/IL,B=104*H+(2*F-2+c%IL), X=4+5*(c%IL);
    wire issue;wire [48:0] op;wire [31:0] stamp;
    wire live=dut.program_running_o;
    if(wide_lane(c))begin
      assign issue=dut.gen_hemisphere[H].u_half.launch[X];assign op=49'(dut.gen_hemisphere[H].u_half.word_q[X]);
      assign stamp=dut.gen_hemisphere[H].u_half.issue_stamp[X];
    end else begin
      assign issue=dut.local_mem_issue_valid[B];assign op=49'(dut.local_mem_issue_instruction[32*B+:32]);
      assign stamp=dut.local_mem_issue_cycle[32*B+:32];
    end
    always @(posedge clk)if(rst&&(testname inside {"W1","W3","W5","W5_REF","QCTL","I_RECOVERY"}))begin
      if(live&&dut.schedule_cycle==0)begin flip_count[c]++;flip_at[c]=cycle;$display("GLOBAL_START lane=%0d epoch=%0d edge=%0d",c,flip_count[c],cycle);end
      if(issue)begin
        int seg,k;logic [48:0] expected;seg=launches[c]/NCX;k=launches[c]%NCX;
        expected=wide_lane(c)?49'(seg):49'(((37+seg)<<15)|(9<<3));
        if(flip_count[c]!=seg+1||op!==expected||stamp!==32'(k*INTERVAL)||cycle-flip_at[c]!=k*INTERVAL)
          $fatal(1,"actual FU issue ch=%0d seg=%0d k=%0d op=%h stamp=%0d physical=%0d",c,seg,k,op,stamp,cycle-flip_at[c]);
        launches[c]++;
      end
    end
  end
  always @(posedge clk)if(rst && testname inside {"W1","W3","W5","W5_REF"} && dut.first_fault.valid)
    $fatal(1,"first fault before completion edge=%0d schedule=%0d first=%h FE=%h SR=%h MXM=%h MEM=%h",
      cycle,dut.schedule_cycle,dut.first_fault,dut.half_frontend_fault,dut.half_conflict,dut.mxm_fault_o,dut.mem_fault_o);
  assign ir=dut.rec_ready;
  bit mode_due,mode_checked,bg_overlap;
  int wire_debt;
  always @(posedge clk)if(rst)begin
    if(mode_due)begin
      if(dut.u_miu_planes.dm!==M'((1<<default_data_ports(M,BOOT))-1))$fatal(1,"mode not visible one edge after commit");
      mode_due<=0;mode_checked<=1;
    end
    if(testname=="W3"&&dut.u_miu_planes.csr.have_a&&dut.u_miu_planes.csr.have_w&&dut.u_miu_planes.csr.wa==4)begin
      if(wire_debt<=0)$fatal(1,"mode switch did not cover live bursts");
      mode_due<=1;
    end
    for(int p=0;p<M;p++)begin
      if(tx[p].arvalid&&rx[p].arready)wire_debt++;
      if(rx[p].rvalid&&tx[p].rready&&rx[p].r.last)wire_debt--;
    end
    if(testname=="W3"&&(|(dut.weight_wave&dut.mreq&dut.mready))&&
       dut.program_running_o)bg_overlap=1;
  end
  int cold_begin=-1,cold_end=-1,cold_wr,cold_stall; bit [NI-1:0] cold_seen;
  always @(posedge clk)if(rst&&testname=="W1")begin
    for(int j=0;j<NI;j++)begin
      if(cmd[j]&&!meta[j].slot&&meta[j].opcode==LOAD_IMEM&&cold_begin<0)cold_begin=cycle;
      if(cold_end<0 && dut.rec_valid[j] && !dut.records[j].prime)begin
        if(dut.rec_ready[j])cold_wr++;else cold_stall++;
      end
      if(dut.rec_valid[j]&&dut.rec_ready[j]&&dut.records[j].prime)cold_seen[j]=1;
    end
    if((&cold_seen)&&cold_end<0)cold_end=cycle;
  end
  bit hol_window;int ireserved_window,hol_edges,hol_start;
  always @(posedge clk)if(rst&&hol_window)begin
    hol_edges++;
    for(int j=0;j<M;j++)if(dut.u_miu_planes.im[j]&&rx[j].rvalid&&tx[j].rready&&rx[j].r.id[7:6]==INS)ireserved_window++;
  end
  int first_req[M][256],latency[$],beats[M],commits[M],ireqs,dreqs,goal_vec;
  int aw_count[M],b_count[M],iwbeats,iw_first,iw_last;bit saw_index;
  // W3 has two STORE descriptors on channel 0. Event 24 is sticky and
  // names only the first destination. Attribute the later AW/B by actual
  // address and physical AXI ID; keep checking the first event on every edge.
  bit w3_tail_id[M][256];int w3_tail_aw,w3_tail_b;
  localparam int NW=2*waves(M);
  int context_ret[NW],ret_total;logic [M-1:0] split_seen;
  for(genvar c=0;c<M;c++)always @(posedge clk)if(rst&&dut.u_miu_planes.g_mover[c].loads.rf&&
    dut.u_miu_planes.g_mover[c].loads.got==2)split_seen[c]<=1;
  always @(posedge clk)if(rst)begin
    if(|(iv&ir))begin if(iwbeats==0)iw_first=cycle;iw_last=cycle;end
    iwbeats+=$countones(iv&ir);
    for(int p=0;p<M;p++)begin
      if(testname=="W5"&&streams=='0&&((|(dut.mreq&dut.mready))||(|dut.mret)))
        $fatal(1,"D wave accepted or retired without any scheduler grant");
      if(tx[p].arvalid&&rx[p].arready)begin
        first_req[p][tx[p].ar.id]=cycle;
        if(tx[p].ar.id[7:6]==INS)ireqs++;
        if(tx[p].ar.id[7:6]==DATA)begin dreqs++;
          if(tx[p].ar.addr==64'h10_0000+3*512)saw_index=1;end
      end
      if(rx[p].rvalid&&tx[p].rready)begin beats[p]++;
        if(rx[p].r.last&&rx[p].r.id[7:6]==INS)latency.push_back(cycle-first_req[p][rx[p].r.id]);
      end
      for(int j=dbase(M,p);j<dbase(M,p+1);j++)if(dut.mret[j]&&!dut.merr[j])begin
        commits[p]++;context_ret[j]++;ret_total++;
      end
      if(tx[p].awvalid&&rx[p].awready)begin
        bit tail_store;
        tail_store=testname=="W3"&&tx[p].aw.addr>=64'h3b00000&&tx[p].aw.addr<64'h3b00000+384*V;
        w3_tail_id[p][tx[p].aw.id]<=tail_store;
        aw_count[tx[p].aw.id[5:3]]++;
        if(tail_store)begin
          if(tx[p].aw.id[5:3]!=0)$fatal(1,"W3 second STORE attributed to wrong channel");
          w3_tail_aw++;
        end
      end
      if(rx[p].bvalid&&tx[p].bready)begin
        b_count[rx[p].b.id[5:3]]++;
        if(w3_tail_id[p][rx[p].b.id])w3_tail_b++;
      end
    end
    for(int c=0;c<M;c++)begin
      if(ev[16+c]&&commits[c]<goal_vec)$fatal(1,"LOAD event before last native retire");
      if(ev[24+c]&&(commits[c]<2*goal_vec||
         aw_count[c]<=(c==0?w3_tail_aw:0)||
         aw_count[c]-(c==0?w3_tail_aw:0)!=b_count[c]-(c==0?w3_tail_b:0)))
        $fatal(1,"STORE event before B responses/native gather channel=%0d AW/B=%0d/%0d tail=%0d/%0d retires=%0d",c,aw_count[c],b_count[c],w3_tail_aw,w3_tail_b,commits[c]);
    end
    if(testname=="W3"&&ev[49]&&
       (!w3_tail_aw||w3_tail_aw!=w3_tail_b||commits[0]<2*goal_vec+2*384))
      $fatal(1,"W3 second STORE before last native retire/B: tail AW/B=%0d/%0d retires=%0d",w3_tail_aw,w3_tail_b,commits[0]);
    cycle<=cycle+1;if(cycle>500000)$fatal(1,"timeout case=%s events=%h isolation=%b",testname,ev,iso);
  end
  task automatic mmio(input int a,input logic [31:0] x,input int expect_b=0);
    @(negedge clk);ctl.wa=16'(a);ctl.av=1;
    do @(posedge clk);while(!cr.ar);
    @(negedge clk);ctl.av=0;ctl.data=x;ctl.strb=15;ctl.wv=1;
    do @(posedge clk);while(!cr.wr);
    @(negedge clk);ctl.wv=0;do @(posedge clk);while(!cr.bv);
    if(cr.b!==2'(expect_b))$fatal(1,"CSR write %h resp %d expected %d",a,cr.b,expect_b);
  endtask
  task automatic read_csr(input int a,output logic [31:0] x);
    @(negedge clk);ctl.ra=16'(a);ctl.rv=1;
    do @(posedge clk);while(!cr.rar);
    @(negedge clk);ctl.rv=0;do @(posedge clk);while(!cr.rv);
    if(cr.r!==0)$fatal(1,"CSR read %h",a);x=cr.data;
  endtask
  function automatic int ring_addr(bit ins,int ch);return (ins?'h1000:'h2000)+64*ch;endfunction
  function automatic int ring_base(bit ins,int ch);return (ins?'h10000:'h20000)+4096*ch;endfunction
  task automatic config_ring(bit ins,int ch);
    int a;a=ring_addr(ins,ch);mmio(a,ring_base(ins,ch));mmio(a+4,0);mmio(a+8,4);
  endtask
  task automatic cq(bit ins,int ch,int goal,int bad=0);
    logic [31:0] n;do read_csr(ring_addr(ins,ch)+20,n);while(n!==goal);
    read_csr(ring_addr(ins,ch)+24,n);if(n!==bad)$fatal(1,"CQ plane I=%d ch=%d errors=%d expected=%d",ins,ch,n,bad);
  endtask
  function automatic logic [7:0] pat(longint unsigned a);
    return 8'(a^(a>>7)^(a>>14)^'hb9);
  endfunction
  // LSB-first packed-v1: each context has its own extended template, not padding.
  // Dictionary entry 0 advances the logical clock by INTERVAL without changing the row.
  task automatic image(int ch,int seq,bit slot,bit wide);
    i_desc_t d;int src,width,rw,bits,nbytes,nw;bit [32767:0] bufbits;
    src='h40_0ff3+ch*'h20000+int'(slot)*'h8000;width=wide?128:96;rw=wide?1:RBITS;
    bufbits='0;bufbits[27:0]=(NCX<<4)|(wide?5:7);bits=width;
    bufbits[bits+:3]=1;bits+=3;bufbits[bits+:22]=INTERVAL;bits+=36;
    bits+=32;if(!wide)bufbits[bits+:RBITS]=RBITS'(37+int'(slot));bits+=rw;
    for(int k=0;k<NCX;k++)begin
      bits++;bufbits[bits]=1;bits++; // single run, extended header
      if(wide)begin bufbits[bits]=slot;bits++;end
      else begin bufbits[bits+:32]=32'(((37+int'(slot))<<15)|(9<<3));bits+=32;end
      bufbits[bits+:32]=1;bufbits[bits+32+:32]=1;bufbits[bits+96+:32]=1;bufbits[bits+128+:32]=1;
      bufbits[bits+192+:2]=wide?0:1;bits+=194;
      if(k!=0)bits++; // dictionary symbol zero
    end
    nw=(bits+width-1)/width;nbytes=nw*(width/8);image_bytes[ch]=nbytes;
    if(bits>$bits(bufbits)||7+nw>(wide?lpu_pkg::dma_mixed_mxm_imem_depth(V):lpu_pkg::dma_mixed_mem_imem_depth(V)))$fatal(1,"image geometry");
    for(int n=0;n<nbytes;n++)dram.put(src+n,bufbits[8*n+:8]);
    for(int k=0;k<2;k++)begin
      d='0;d.opcode=k?END_PROGRAM:LOAD_IMEM;d.hem=ch/IL;
      d.kind=wide?7:0;d.queue_id=wide?mx_id(ch):bank_id(ch);d.base=7;d.words=nw;d.addr=src;d.fmt128=wide;d.bytes=nbytes;
      d.signal_id=k==1?(8'h80|8'(ch)):0;
      for(int n=0;n<32;n++)dram.put(ring_base(1,ch)+32*((seq+k)&15)+n,d[n*8+:8]);
    end
  endtask
  task automatic start_segment();
    logic [31:0] st,ff;
    for(int k=0;k<30000;k++)begin
      read_csr('h24,st);
      if(st[3])begin read_csr('h28,ff);$fatal(1,"segment rejected: first fault %h",ff);end
      if(st[0])begin
        // The first parameter load is scheduled at cycle zero. Its operand must
        // already have traversed the physical SRF columns when START is accepted.
        if(testname inside {"W1","W3","W5","W5_REF","FU_LOCAL","FU_LUT_COLLISION"})begin
          preload_param_stream=1;repeat(2*F+3*T+4)@(negedge clk);
        end
        mmio('h20,1);preload_param_stream=0;return;
      end
    end
    $fatal(1,"segment never ready");
  endtask
  task automatic next_segment();
    wait(dut.prog_done);mmio('h20,2);
  endtask
  task automatic check_image(int ch,bit slot);
    int epoch,goal;epoch=slot?2:1;goal=epoch*NCX;
    $display("CHECK_ISSUE ch=%0d epoch=%0d goal=%0d starts=%0d issued=%0d cycle=%0d",ch,epoch,goal,flip_count[ch],launches[ch],cycle);
    while(launches[ch]<goal)@(negedge clk);
    if(flip_count[ch]!==epoch||launches[ch]!==goal)$fatal(1,"wrong execution count ch=%0d epoch=%0d starts=%0d issued=%0d required=%0d",ch,epoch,flip_count[ch],launches[ch],goal);
  endtask
  task automatic data_pair(int ch,bit indexed,int count_v,int offset=0);
    d_desc_t d;int src,dst,idx,actual;
    src='h10_0000+ch*'h10000+(indexed?0:'hfe0);dst='h80_0000+ch*'h10000+'hff0+(V==32?16:0);
    idx='h09_0004+ch*32;actual=src+(indexed?3*512:0);
    for(int n=0;n<4;n++)dram.put(idx+n,n==0?3:0);
    for(int n=-1;n<=count_v*V;n++)begin dram.put(actual+n,pat(actual+n));dram.put(dst+n,'h6e);end
    for(int k=0;k<2;k++)begin
      d='0;d.opcode=k?DIRECT_STORE:(indexed?INDEXED_LOAD:DIRECT_LOAD);
      d.hem=ch/(M/2);d.bank=7'(ch%(M/2));d.stream=5'(32-waves(M)+ch%(M/2));
      d.count=count_v;d.stride=V;d.row=23;d.row_step=1;d.addr=k?dst:src;
      if(indexed&&!k)begin d.ext[63:0]=idx;d.ext[95:64]=5;end
      d.signal_id=8'h80|8'(16+ch+8*k);
      if(k)d.dep_id=8'h80|8'(16+ch);
      for(int n=0;n<64;n++)dram.put(ring_base(0,ch)+64*((offset+k)&15)+n,d[n*8+:8]);
    end
  endtask
  task automatic check_data(int ch,bit indexed,int nvec);
    int src,dst;src='h10_0000+ch*'h10000+(indexed?3*512:'hfe0);
    dst='h80_0000+ch*'h10000+'hff0+(V==32?16:0);
    if(!ev[16+ch]||!ev[24+ch]||commits[ch]<2*nvec)$fatal(1,"missing native retire/event %d",ch);
    for(int n=0;n<nvec*V;n++)if(dram.getb(dst+n)!==pat(src+n))$fatal(1,"STORE mismatch ch=%d byte=%d",ch,n);
    if(dram.getb(dst-1)!==8'h6e||dram.getb(dst+nvec*V)!==8'h6e)$fatal(1,"STORE byte mask");
  endtask
  task automatic test_peer_plane();
    p_desc_t d;logic [31:0] n,e;
    // Two local rings: SEND must wait for all three RECV rows to actually retire.
    d='0;d.opcode=PEER_RECV;d.hem=1;d.bank=2;d.row=71;d.stream=30;d.lane=3;d.count=3;d.signal_id='hb0;
    tcm[0][0]=d;d.opcode=PEER_SEND;d.dep_id='hb0;d.signal_id='hb1;tcm[1][0]=d;
    d='0;d.opcode=PEER_BARRIER;d.dep_id='hb1;d.signal_id='hb2;tcm[1][1]=d;
    d.remote_node=1;d.signal_id='hb3;tcm[1][2]=d;
    for(int j=0;j<2;j++)begin mmio('h3000+64*j,'h80000+4096*j);mmio('h3008+64*j,4);end
    mmio('h3050,3);mmio('h3010,1);
    do read_csr('h3054,n);while(n!=3);read_csr('h3058,e);
    if(e!=1||received!=3||sent!=3||credits!=3||tcm_read!=4||ev[51:48]!==4'b0111||rb!=0||wb!=0)
      $fatal(1,"P-plane CQ/link/TCM/event isolation failed");
    $display("PASS scope=DMA_boundary case=P_PLANE M=%0d T=%0d tc_desc=%0d recv=%0d send=%0d",M,T,tcm_read,received,sent);
  endtask
  task automatic pair_node();
    p_desc_t p;d_desc_t d;logic [31:0] n;
    localparam int N=12;
    int a,src,dst;src='h180000;dst='h580000;
    for(int j=0;j<N*V;j++)begin if(NODE==0)dram.put(src+j,pat(src+j));dram.put(dst+j,'h6d);end
    dram.put(dst-1,17);dram.put(dst+N*V,29);
    config_ring(0,0);
    d='0;d.opcode=NODE==0?DIRECT_LOAD:DIRECT_STORE;d.count=N;d.stride=V;d.row=37;d.row_step=1;d.bank=1;
    d.stream=32-waves(M);d.addr=NODE==0?src:dst;d.dep_id=NODE==0?0:'hb0;d.signal_id=8'ha0;
    for(int j=0;j<64;j++)dram.put(ring_base(0,0)+j,d[8*j+:8]);
    p='0;p.opcode=NODE==0?PEER_SEND:PEER_RECV;p.row=37;p.count=N;p.stream=29;p.bank=1;p.lane=3;
    p.dep_id=NODE==0?'ha0:0;p.signal_id='hb0;tcm[0][0]=p;
    mmio('h3000,'h80000);mmio('h3008,4);mmio('h3010,1);mmio(ring_addr(0,0)+16,1);
    cq(0,0,1);do read_csr('h3014,n);while(n!=1);read_csr('h3018,n);
    if(n!==0||!ev[48]||!ev[32]||tcm_read!=1||iso!=0)$fatal(1,"two-chip CQ node=%0d",NODE);
    if(NODE==0 && sent!=N)$fatal(1,"wire TX count %d",sent);
    if(NODE==1)begin
      if(credits!=N||dram.getb(dst-1)!==17||dram.getb(dst+N*V)!==29)$fatal(1,"wire return count or page guards");
      for(int j=0;j<N*V;j++)if(dram.getb(dst+j)!==pat(src+j))$fatal(1,"peer link -> remote native MEM -> STORE byte %d",j);
    end
    node_done=1;
  endtask
  int qphase;
  task automatic put_desc(int c,int pos,input d_desc_t d);
    for(int k=0;k<64;k++)dram.put(ring_base(0,c)+64*(pos&15)+k,d[8*k+:8]);
  endtask
  int expert_bus,invalid_bus;bit kv_during_weight;
  always @(posedge clk)if(rst&&testname=="W4")for(int p=0;p<M;p++)if(tx[p].arvalid&&rx[p].arready&&tx[p].ar.id[7:6]==DATA)begin
    if(tx[p].ar.addr inside {['h600000:'h601fff]})expert_bus++;
    if(tx[p].ar.addr inside {['h604000:'h605fff]})invalid_bus++;
    if(tx[p].ar.id[5:3]==M/2&&dut.u_miu_planes.weight.busy&&dut.u_miu_planes.weight.owner==1)kv_during_weight=1;
  end
  task automatic test_weight();
    localparam int N=96,KV=512/V,KCH=M/2;
    d_desc_t a,b,o;logic [31:0] n;int cold,begin_w4;longint unsigned wr0,rd0;
    goal_vec=KV;
    for(int c=0;c<M;c++)config_ring(0,c);
    mmio('h2800,7);mmio('h2804,0);mmio('h2808,1);
    mmio('h2840,1<<4);mmio('h2860,1<<5);mmio('h2828,0);mmio('h2830,200000);
    if(!ARM)begin
      mmio('h2838,(4<<11)|2);mmio('h283c,1);
      mmio('h2880,0);mmio('h2880,2);mmio('h2880,2);mmio('h2880,2);
      for(int s=0;s<4;s++)begin
        mmio('h2880,'h600000+s*'h1000+(s>=2?'h2000:0));mmio('h2880,0);mmio('h2880,N);
        mmio('h2880,0);mmio('h2880,2);mmio('h2880,1);
        mmio('h2880,s==3?lpu_pkg::bank_rows_for_tiles(T):64+s*N);mmio('h2880,31);
      end
    end
    a='0;a.opcode=BG_WEIGHT_LOAD;a.count=N;a.stride=V;a.row=64;a.row_step=1;a.bank=4;a.stream=30;
    a.addr='h590000;a.ext={64'd200000,64'd0,64'd11,64'd7};a.signal_id='hb0;put_desc(0,0,a);
    o=a;o.opcode=DIRECT_STORE;o.addr='h680000;o.dep_id='hb0;o.signal_id=0;put_desc(0,1,o);
    for(int j=0;j<N*V;j++)dram.put(a.addr+j,pat(a.addr+j));
    b=a;b.lease=1;b.mask_idx=1;b.bank=5;b.stream=31;b.ext[127:64]=12;b.signal_id='hb1;b.addr='h600000;
    if(!ARM)begin b.opcode=EXPERT_LOAD;b.ext[255:128]=0;b.ext[170:139]=32'h80000000;end
    for(int s=0;s<2;s++)for(int j=0;j<N*V;j++)dram.put('h600000+s*'h1000+j,pat('h600000+s*'h1000+j));
    if(ARM)begin // software already validated BOTH segments; hardware publishes only the final one
      d_desc_t next_b; b.lease=3;next_b=b;next_b.addr+=4096;next_b.row+=N;next_b.lease=7;b.signal_id=0;
      put_desc(1,1,next_b);
    end
    put_desc(1,0,b);o=b;o.opcode=DIRECT_STORE;o.count=2*N;o.stride=V;o.row_step=1;
    o.addr='h690000;o.dep_id='hb1;o.signal_id=0;put_desc(1,ARM?2:1,o);
    data_pair(KCH,1,KV);
    // The KV client is never the expert's reserved companion. Fetch both
    // headers early; BG completion starts KV while expert 0 still has real work.
    begin d_desc_t kvd;for(int j=0;j<64;j++)kvd[8*j+:8]=dram.getb(ring_base(0,KCH)+j);
      kvd.dep_id='hb0;put_desc(KCH,0,kvd);end
    begin_w4=cycle;wr0=wb;rd0=rb;mmio(ring_addr(0,0)+16,2);mmio(ring_addr(0,1)+16,ARM?3:2);mmio(ring_addr(0,KCH)+16,2);
    cq(0,0,2);cq(0,1,ARM?3:2);cq(0,KCH,2);check_data(KCH,1,KV);
    $display("W4_MIX M=%0d T=%0d cycles=%0d useful_B=%0d useful_GBps=%f DDR_R_B=%0d DDR_W_B=%0d expert_AR=%0d",M,T,cycle-begin_w4,2*(3*N+KV)*V,2*(3*N+KV)*V/(2.0*(cycle-begin_w4)),rb-rd0,wb-wr0,expert_bus);
    read_csr('h280c,n);if(n[3:0]!==15||!kv_during_weight||!ev[48]||!ev[49])$fatal(1,"weight/kv/lease coverage");
    for(int j=0;j<N*V;j++)if(dram.getb('h680000+j)!==pat(a.addr+j))$fatal(1,"BG payload %d",j);
    for(int j=0;j<2*N*V;j++)
      if(dram.getb('h690000+j)!==pat('h600000+(j/(N*V))*'h1000+j%(N*V)))$fatal(1,"expert payload %d",j);
    if(!ARM)begin
      cold=expert_bus;put_desc(1,2,b);mmio(ring_addr(0,1)+16,3);cq(0,1,3);
      if(cold==0||expert_bus!=cold)$fatal(1,"resident expert reloaded");
      mmio('h281c,12);mmio('h2824,1);b.ext[137:128]=1;b.ext[127:64]=13;b.signal_id='hb2;
      put_desc(1,3,b);mmio(ring_addr(0,1)+16,4);cq(0,1,4,1);
      if(ev[50]||invalid_bus!=0)$fatal(1,"bad last table segment allowed an earlier payload");
    end else begin
      // ARM may not publish a multi-segment page at the first segment.
      mmio('h281c,12);mmio('h2824,1);cold=expert_bus;
      b.ext[127:64]=13;b.signal_id='hb2;put_desc(1,3,b);mmio(ring_addr(0,1)+16,4);cq(0,1,4,1);
      if(ev[50]||expert_bus!=cold)$fatal(1,"ARM early publication passed header admission");
    end
    mmio('h281c,11);mmio('h2824,0);read_csr('h2810,n);
    // An accepted AR can drain, but no wave may escape a revoked window.
    streams[0][30]=0;a.ext[255:192]=64'(n)+400;a.ext[127:64]=14;a.signal_id='hb3;
    put_desc(0,2,a);mmio(ring_addr(0,0)+16,3);cq(0,0,3,1);streams[0][30]=1;
    read_csr('h280c,n);if(ev[51]||n[2]||!n[0]||iso!=0)$fatal(1,"expired page published or uncertain lease freed");
    $display("PASS scope=DMA_boundary case=W4 M=%0d T=%0d ARM=%0d checked_weights=%0d B",M,T,ARM,3*N*V);
  endtask
  // Same product SRAM, native Wave and STORE datapath as W4. Unlike W4,
  // these two authorized streams are distinct: stall only the older one.
  task automatic parallel_weights();
    localparam int N=41;
    d_desc_t d;int lo[2],dst[2],before_cyc,n;logic [31:0] cq_head;
    lo[0]='h400000+4096-V;lo[1]='h410000+4096-V;dst[0]='h500000;dst[1]='h510000;
    config_ring(0,0);mmio('h2800,7);mmio('h2808,1);mmio('h2840,ARM?16:48);mmio('h2860,32);
    mmio('h2828,0);mmio('h2830,20000);
    if(!ARM)begin
      mmio('h2838,(2<<11)|1);mmio('h283c,1);mmio('h2880,0);mmio('h2880,2);
      for(int s=0;s<2;s++)begin
        mmio('h2880,lo[s]);mmio('h2880,0);mmio('h2880,N);mmio('h2880,0);
        mmio('h2880,2);mmio('h2880,s);mmio('h2880,11+s*80);mmio('h2880,30+s);
      end
      d='0;d.opcode=EXPERT_LOAD;d.ext[63:0]=7;d.ext[127:64]=11;d.ext[170:139]=32'hc0000000;
      d.signal_id='hb0;put_desc(0,0,d);
    end
    for(int s=0;s<2;s++)begin
      for(int j=0;j<N*V;j++)dram.put(lo[s]+j,pat(lo[s]+j));
      dram.put(dst[s]-1,'h3c);dram.put(dst[s]+N*V,'hc3);
      d='0;d.bank=4+s;d.stream=30+s;d.row=11+s*80;d.row_step=1;d.count=N;d.stride=V;
      if(ARM)begin
        d.opcode=BG_WEIGHT_LOAD;d.addr=lo[s];d.lease=s;d.mask_idx=s;
        d.ext={64'd20000,64'd0,64'd11,64'd7};d.signal_id=8'hb0+s;put_desc(0,s,d);
      end
      d.opcode=DIRECT_STORE;d.addr=dst[s];d.dep_id=8'hb0+(ARM?s:0);d.signal_id=0;put_desc(0,(ARM?2:1)+s,d);
    end
    streams[0][30]=0;before_cyc=cycle;mmio(ring_addr(0,0)+16,ARM?4:3);
    while(context_ret[1]<N&&cycle-before_cyc<3000)@(negedge clk);
    read_csr(ring_addr(0,0)+20,cq_head);
    if(context_ret[1]!=N||context_ret[0]!=0||cq_head!==0||ev[49:48]!==0||dut.mreadable!=='0)
      $fatal(1,"parallel page: older=%d younger=%d CQ=%d events=%h",context_ret[0],context_ret[1],cq_head,ev);
    n=cycle-before_cyc;@(negedge clk);streams[0][30]=1;
    cq(0,0,ARM?4:3);
    for(int s=0;s<2;s++)begin
      for(int j=0;j<N*V;j++)if(dram.getb(dst[s]+j)!==pat(lo[s]+j))$fatal(1,"weight STORE s=%d byte=%d",s,j);
      if(dram.getb(dst[s]-1)!==8'h3c||dram.getb(dst[s]+N*V)!==8'hc3)$fatal(1,"weight STORE bounds");
    end
    if(!ev[48]||(ARM&&!ev[49])||iso!==0||(T==2&&!split_seen[0]))$fatal(1,"missing page or paired R");
    $display("PASS scope=DMA_boundary case=W4_PAR M=%0d T=%0d ARM=%0d older_held=0 younger_ret=%0d CQ_before=%0d elapsed_before_release=%0d readback_B=%0d",M,T,ARM,N,cq_head,n,2*N*V);
  endtask
  task automatic test_qctl();
    logic [31:0] n;logic [95:0] record;int q;int got;
    mmio('h4168,1);mmio('h4120,9);mmio('h4124,0);
    for(int k=0;k<2;k++)begin
      q=k*lpu_pkg::MEM_BANKS_PER_HEMISPHERE;
      mmio('h4150,q|(k<<8)|(1<<17));mmio('h4164,1);
      do read_csr('h4130,n);while(n[2]);
      record=lpu_qctl_pkg::qctl_pack_record(0,lpu_qctl_pkg::QCTL_OPCODE_WAIT_EVENT,31);
      mmio('h4154,k);mmio('h4158,record[31:0]);mmio('h415c,record[63:32]);mmio('h4160,record[95:64]);mmio('h4164,2);
      do read_csr('h4130,n);while(n[3]);
      mmio('h4100+4*(q/32),32'd1<<(q%32));
    end
    do read_csr('h4130,n);while(!n[6]);
    mmio('h4128,31);mmio('h4168,2);mmio('h412c,(48<<8)|40);
    if(ev[48])$fatal(1,"receipt before actual event");
    // PRIME a real bank while two other queues wait. Only their receipt may START it.
    config_ring(1,0);image(0,0,0,0);
    begin i_desc_t swap_d;for(int j=0;j<32;j++)swap_d[8*j+:8]=dram.getb(ring_base(1,0)+32+j);
      swap_d.dep_id='hb0;for(int j=0;j<32;j++)dram.put(ring_base(1,0)+32+j,swap_d[8*j+:8]);end
    mmio(ring_addr(1,0)+16,2);cq(1,0,1);repeat(16)@(negedge clk);
    if(flip_count[0]!=0||launches[0]!=0)$fatal(1,"slot issued before its QCTL receipt");
    // Use another I-ring SIGNAL descriptor, not a forced QCTL input.
    begin i_desc_t x;x='0;x.opcode=SIGNAL_EVENT;x.hem=1;x.signal_id='ha8;
      for(int j=0;j<32;j++)dram.put(ring_base(1,NI-1)+j,x[j*8+:8]);end
    begin i_desc_t x;x='0;x.hem=1;x.opcode=END_PROGRAM;for(int j=0;j<32;j++)dram.put(ring_base(1,NI-1)+32+j,x[8*j+:8]);end
    config_ring(1,NI-1);mmio(ring_addr(1,NI-1)+16,2);
    cq(1,NI-1,2);cq(1,0,2);start_segment();check_image(0,0);do read_csr('h4134,n);while(n!=1);
    read_csr('h4138,n);if(n!==31)$fatal(1,"receipt tag");read_csr('h413c,n);
    if(n!==9||!ev[48]||dut.qctl_fault_o)$fatal(1,"receipt epoch/release");
    mmio('h4120,8);mmio('h412c,32'h80003400,2); // same tag, stale generation
    if(qphase!=1)$fatal(1,"no same-edge release across hemispheres");
    $display("PASS scope=DMA_boundary case=QCTL M=%0d T=%0d event=40 receipt=48 generation=9",M,T);
  endtask
  always @(posedge clk)if(rst&&testname=="QCTL"&&(|dut.gen_qctl.u_qctl_fabric.fire))begin
    if(dut.gen_qctl.u_qctl_fabric.fire!==((228'd1<<lpu_pkg::MEM_BANKS_PER_HEMISPHERE)|228'd1))
      $fatal(1,"partial QCTL phase");
    qphase++;
  end
  // Scheduled prefill microkernel, not an external model or a software oracle.
  // Eight real bank READ programs supply one quantized weight plane, its BF16
  // scale and zero point, and two BF16 activation pairs to MXM0.
  localparam int TOKENS=512;
  int ipos[NI],published[NI];int pf_pos,pf_output[T],pf_computes,pf_bg,pf_shadow;
  logic [7:0] pf_byte[8]='{8'h01,8'h80,8'h3f,8'h00,8'h00,8'h40,8'h40,8'h40};
  always @(posedge clk)if(rst&&testname=="W3_PREFILL")begin
    if(dut.gen_hemisphere[0].u_half.launch[6])pf_computes++;
    if(pf_computes>0&&pf_computes<TOKENS&&|(dut.weight_wave&dut.mreq&dut.mready))pf_bg++;
    if(dut.program_running_o&&(|iv))pf_shadow++;
    if(|{dut.half_frontend_fault,dut.half_conflict,dut.mxm_fault_o,dut.mem_fault_o})
      $fatal(1,"prefill hardware fault cycle=%d compute=%d",cycle,pf_computes);
    for(int t=0;t<T;t++)if(dut.gen_hemisphere[0].u_half.gen_mxm[0].g_native.u_execution.rv[t])begin
      logic [31:0] expected_word;logic [15:0] tag;
      tag=dut.gen_hemisphere[0].u_half.gen_mxm[0].g_native.u_execution.u_core.result_tag_o[16*t+:16];
      if(tag!==16'(pf_output[t])||pf_output[t]>=2*TOKENS)$fatal(1,"prefill reordered output tile=%d got tag=%d expected=%d",t,tag,pf_output[t]);
      expected_word=pf_output[t]<TOKENS?(T==2?32'h42000000:32'h42800000):(T==2?32'h42400000:32'h42c00000);
      for(int k=0;k<8;k++)if(dut.gen_hemisphere[0].u_half.gen_mxm[0].g_native.u_execution.result[256*t+32*k+:32]!==expected_word)
        $fatal(1,"prefill cycle=%d tile=%d token=%d lane=%d got=%h expected=%h",cycle,t,pf_output[t],k,
          dut.gen_hemisphere[0].u_half.gen_mxm[0].g_native.u_execution.result[256*t+32*k+:32],expected_word);
      pf_output[t]++;
    end
  end
  task automatic init_program_rings();
    for(int i=0;i<NI;i++)begin config_ring(1,i);mmio(ring_addr(1,i)+8,6);end
  endtask
  task automatic append_ins(int l,input i_desc_t d);
    for(int j=0;j<32;j++)dram.put(ring_base(1,l)+32*(ipos[l]%64)+j,d[j*8+:8]);ipos[l]++;pf_pos++;
  endtask
  task automatic ientry(input i_desc_t d);
    append_ins(IL*int'(d.hem)+owner(IL,d.kind,d.queue_id),d);
  endtask
  task automatic publish_images();
    for(int i=0;i<NI;i++)if(ipos[i]!=published[i])begin
      i_desc_t x;x='0;x.hem=i/IL;x.opcode=END_PROGRAM;append_ins(i,x);
      mmio(ring_addr(1,i)+16,ipos[i]);published[i]=ipos[i];
    end
    for(int i=0;i<NI;i++)if(ipos[i]!=0)cq(1,i,ipos[i]);
    start_segment();
  endtask
  task automatic warm_kernel(input int kind,id,slot,inst,due,reps);
    int src,w,p,nb,ob,qk,nw;logic [1023:0] packet;i_desc_t d;
    w=kind?128:96;qk=kind==1?0:kind==3?1:kind==2?2:kind==7?3:4;
    nb=kind?lpu_mxm_isa_pkg::macro_native_bits(qk):32;ob=kind?lpu_mxm_isa_pkg::macro_operand_bits(qk):RBITS;
    src='hc00000+256*pf_pos;packet='0;packet[27:0]=kind?21:23;p=w+3;
    packet[p+:32]=due;p+=32;if(!kind)packet[p+:RBITS]=4;p+=ob;
    p++;packet[p]=1;p++;for(int j=0;j<nb;j++)packet[p+j]=inst[j];p+=nb;
    packet[p+:32]=reps;packet[p+32+:32]=1;packet[p+96+:32]=1;packet[p+128+:32]=1;
    packet[p+192+:2]=kind?0:1;p+=194;nw=(p+w-1)/w;
    for(int j=0;j<nw*(w/8);j++)dram.put(src+j,packet[j*8+:8]);
    d='0;d.kind=4'(kind);d.queue_id=8'(id);d.fmt128=kind!=0;
    d.base=3;d.words=16'(nw);d.bytes=nw*(w/8);d.addr=64'(src);
    d.opcode=LOAD_IMEM;ientry(d);
  endtask
  // Product rings, real DDR bursts and local iMEMs. No force or internal command injection.
  int vx_dispatch,vx_exec,vx_writes,tr_count[T][2],rot_count[T][2];
  wire [T-1:0][7:0] lut_seen;
  bit lut_overlap;int lut_reads;
  for(genvar t=0;t<T;t++)for(genvar b=0;b<8;b++)begin
    `define LUT dut.gen_vxm_execution.u_vxm_subsystem.u_execution.gen_lut_tile[t].u_tile_lut.g_function[1].g_lane_sram[b].u_sram
    assign lut_seen[t][b]=`LUT.configured_o && `LUT.input_min_o==16'h3800 &&
      `LUT.coefficient_memory[17]==32'h4123_3456;
    `undef LUT
  end
  always @(posedge clk)if(rst && (testname inside {"FU_LOCAL","FU_LUT_COLLISION"}))begin
    `define VX dut.gen_vxm_execution.u_vxm_subsystem
    `define SX dut.gen_hemisphere[0].u_half
    if(`VX.u_execution.gen_tile[0].u_tile.lut_lane_protocol_fault)lut_overlap=1;
    if(|`VX.u_execution.tile_lut_request_valid)lut_reads++;
    if(|`VX.dispatch_valid)begin
      if(`VX.dispatch_valid!==8'hff||`VX.schedule_cycle_i!=12)$fatal(1,"eight-queue dispatch");
      vx_dispatch++;
    end
    if(`VX.execute_valid&&`VX.execute_ready)vx_exec++;
    for(int t=0;t<T;t++)for(int b=6;b<=15;b++)if((b inside {6,7,14,15})&&`VX.east_to_mem_valid_o[(T+t)*32+b])begin
      if(`VX.east_to_mem_data_o[((T+t)*32+b)*64+:64] !== (b%2?{8{(lut_program?(b==7?8'h38:8'h0):8'h3c)}}:64'b0))
        $fatal(1,"VXM FP16 result tile=%d SR=%d actual=%h LUT_program=%b",t,b,`VX.east_to_mem_data_o[((T+t)*32+b)*64+:64],lut_program);
      vx_writes++;
    end
    for(int t=0;t<T;t++)for(int p=0;p<2;p++)begin
      if(`SX.sxm_west_valid[32*t+8+p])begin
        if(`SX.sxm_west_data[(32*t+8+p)*64+:64]!=={8{8'(17*t+3*(tr_count[t][p]%8)+71*p)}})
          $fatal(1,"SXM transpose tile=%d row=%d",t,tr_count[t][p]);
        tr_count[t][p]++;
      end
      if(`SX.sxm_east_valid[32*t+14+p])begin
        if(`SX.sxm_east_data[(32*t+14+p)*64+:64]!==64'(321+13*((t+1)%T)+p))$fatal(1,"rotate tile=%d",t);
        rot_count[t][p]++;
      end
    end
    if(dut.vxm_fault_o || |dut.sxm_fault_o || |dut.half_frontend_fault)begin
      if(testname=="FU_LUT_COLLISION" && lut_program && lut_overlap && dut.vxm_fault_o)begin
        $display("PASS scope=DMA_boundary case=FU_LUT_COLLISION M=%0d T=%0d same_lane_bank_lookup=2 rejected=1",M,T);$finish;
      end else $fatal(1,"local FU fault schedule=%0d SXM=%h half=%h queue=%h bundle=%b ctrl=%b exec=%b tile=%h lut=%h overlap=%b reads=%d",
        dut.schedule_cycle,dut.sxm_fault_o,dut.half_frontend_fault,`VX.queue_fault,`VX.bundle_fault_q,`VX.controller_fault,`VX.execution_fault,`VX.u_execution.tile_fault,
        `VX.u_execution.tile_lut_fault,lut_overlap,lut_reads);
    end
    `undef VX
    `undef SX
  end
  task automatic local_image(int kind,q,input logic [95:0] first_word,second_word);
    int src;i_desc_t d;src='h190000+256*pf_pos;
    for(int j=0;j<12;j++)begin dram.put(src+j,first_word[j*8+:8]);dram.put(src+12+j,second_word[j*8+:8]);end
    d='0;d.kind=4'(kind);d.queue_id=8'(q);d.base=3;d.words=2;d.bytes=24;d.addr=src;
    d.opcode=LOAD_IMEM;ientry(d);
  endtask
  task automatic local_fus();
    logic [95:0] w;logic [53:0] bundle;
    d_desc_t data_desc;
    @(negedge clk);lut_cfg=1;@(negedge clk);lut_cfg=0;lut_wr=1;@(negedge clk);lut_wr=0;
    // Program RECIP[0] once with slope 0, intercept 0.5 (UQ1.15).
    lut_zero_entry=1;lut_wr=1;@(negedge clk);lut_wr=0;lut_zero_entry=0;
    init_program_rings();
    w=0;w[3+:32]=2;w[37+:6]=4;w[43+:6]=40;w[49]=1;w[52+:2]=1;w[56+:11]=1;w[67+:8]=7;
    local_image(5,0,96'h17,w);
    w=0;w[3+:32]=2;w[37+:12]={6'd14,6'd34};w[49]=1;w[50+:2]=2'(T-1);w[52+:2]=1;w[56+:11]=2;
    local_image(6,0,96'h17,w);

    for(int q=0;q<8;q++)begin bundle=0;bundle[6:4]=q==0?6:0;bundle[9:7]=q==0?6:1;
      bundle[12:11]=1;bundle[18:17]=2;bundle[50:19]=3;bundle[13]=q==7;
      local_image(4,q,96'd49,{8'b0,32'h3f800000,bundle,2'b0});end
    publish_images();
    repeat(130)@(negedge clk);
    if(vx_dispatch!=1||vx_exec!=3||vx_writes!=12*T||lut_seen!=='1||dut.program_running_o)
      $fatal(1,"local VXM dispatch=%d executes=%d writes=%d LUT=%h",vx_dispatch,vx_exec,vx_writes,lut_seen);
    foreach(tr_count[t,p])if(tr_count[t][p]!=16||rot_count[t][p]!=3)$fatal(1,"local SXM output counts");
    // Reload all eight iMEMs, without a second configuration or LUT write.
    // Q7 computes RECIP(1.0) using the deliberately non-mathematical entry.
    next_segment();lut_program=1;
    if(testname=="FU_LOCAL")begin
      // Mirrored physical chains share one function read per lane. Feed chain
      // 0 normal FP16 1.0, chain 1 +Inf (direct reciprocal +0, no SRAM read).
      config_ring(0,0);
      for(int k=0;k<4;k++)begin
        int a;a='h370000+512*k;
        for(int b=0;b<V;b++)dram.put(a+b,k==1?8'h3c:k==3?8'h7c:8'h00);
        data_desc='0;data_desc.opcode=DIRECT_LOAD;data_desc.count=1;data_desc.addr=a;
        data_desc.stride=V;data_desc.row=4;data_desc.row_step=1;data_desc.bank=7'(k);data_desc.stream=32-waves(M);
        put_desc(0,k,data_desc);
      end
      mmio(ring_addr(0,0)+16,4);cq(0,0,4);
      for(int k=0;k<4;k++)begin
        warm_kernel(0,k,0,(4<<15)|(1<<8)|((k<2?k:k+14)<<3),0,100);

      end
    end
    for(int q=0;q<8;q++)begin bundle=0;bundle[3:0]=q==7?7:0;
      bundle[6:4]=q==0?(testname=="FU_LOCAL"?4:6):0;bundle[9:7]=q==0?6:1;
      bundle[12:11]=1;bundle[18:17]=2;bundle[50:19]=1;bundle[13]=q==7;
      local_image(4,q,96'd49,{8'b0,32'h3f800000,bundle,2'b0});end
    publish_images();
    if(testname=="FU_LOCAL")begin wait(dut.schedule_cycle==32);@(negedge clk);
      // The physical head mapping is stage=2*block, stream=4*block.
      // Check the actual west input to the VXM before relying on the data.
      for(int t=0;t<T;t++)for(int k=0;k<4;k++)begin
        int sr;logic [63:0] expected;sr=k<2?k:k+14;expected={8{(k==1?8'h3c:k==3?8'h7c:8'h00)}};
        if(dut.mem_to_vxm_west_valid[t*32+sr]!==1'b1 ||
           dut.mem_to_vxm_west_data[(t*32+sr)*64+:64]!==expected)
          $fatal(1,"VXM MEM input tile=%d W%0d valid=%b data=%h expected=%h",t,sr,
            dut.mem_to_vxm_west_valid[t*32+sr],dut.mem_to_vxm_west_data[(t*32+sr)*64+:64],expected);
      end
    end
    repeat(160)@(negedge clk);
    if(vx_dispatch!=2||vx_exec!=4||vx_writes!=16*T||lut_reads==0||lut_overlap||lut_seen!=='1||dut.program_running_o || testname!="FU_LOCAL")
      $fatal(1,"second LUT dispatch=%d executes=%d writes=%d reads=%d busy=%d overlap=%d",vx_dispatch,vx_exec,vx_writes,lut_reads,dut.program_running_o,lut_overlap);
    $display("PASS scope=DMA_boundary case=FU_LOCAL M=%0d T=%0d rings=%0d VXM_FP16=%0d retained_RECIP=0.5 LUT=%h",M,T,pf_pos,vx_writes,lut_seen);
  endtask
  // Real ring-loaded diagonal MEM -> SR -> rotate -> diagonal MEM -> DDR.
  task automatic local_diagonal();
    localparam int SRC='h210000,DST='h220000,OUT='h230000;
    d_desc_t d;logic [95:0] w;
    init_program_rings();config_ring(0,0);
    for(int r=0;r<T;r++)for(int t=0;t<T;t++)for(int b=0;b<8;b++)begin
      dram.put(SRC+r*V+t*8+b,8'(3+37*r+9*t+b));dram.put(DST+r*V+t*8+b,8'hca);
    end
    d='0;d.opcode=DIRECT_LOAD;d.count=T;d.stride=V;d.row=4;d.row_step=1;d.stream=32-waves(M);d.addr=SRC;
    put_desc(0,0,d);d.bank=1;d.addr=DST;put_desc(0,1,d);
    mmio(ring_addr(0,0)+16,2);cq(0,0,2);
    warm_kernel(0,0,0,(4<<15)|(4<<3)|5,0,2048);
    w=0;w[3+:32]=32;w[37+:12]={6'd53,6'd4};w[50+:2]=2'(T-1);
    w[52+:2]=1;w[56+:11]=1023;
    local_image(6,0,96'h17,w);
    warm_kernel(0,1,0,(4<<15)|(1<<8)|(21<<3)|6,96,1);
    publish_images();wait(dut.prog_done);
    d.opcode=DIRECT_STORE;d.addr=OUT;put_desc(0,2,d);
    dram.put(OUT-1,13);dram.put(OUT+V*T,74);mmio(ring_addr(0,0)+16,3);cq(0,0,3);
    for(int r=0;r<T;r++)for(int t=0;t<T;t++)for(int b=0;b<8;b++)begin
      int src;byte unsigned expected;src=(t+1)%T;expected=(r==t)?8'(3+37*src+9*src+b):8'hca;
      if(dram.getb(OUT+r*V+t*8+b)!==expected)
        $fatal(1,"diagonal row=%0d tile=%0d byte=%0d actual=%h expected=%h",r,t,b,dram.getb(OUT+r*V+t*8+b),expected);
    end
    if(dram.getb(OUT-1)!==13||dram.getb(OUT+V*T)!==74||(|dut.sxm_fault_o)||(|dut.half_frontend_fault))
      $fatal(1,"diagonal page guards or frontend fault");
    $display("PASS scope=DMA_boundary case=FU_DIAG M=%0d T=%0d bytes=%0d guards=2",M,T,T*V);
  endtask
  task automatic prefill();
    d_desc_t d;int n,first,last,base,first_out;longint unsigned r0,w0;
    config_ring(0,0);config_ring(0,1);init_program_rings();
    for(int b=0;b<8;b++)begin
      d='0;d.opcode=DIRECT_LOAD;d.bank=7'(b);d.row=4;d.row_step=1;d.count=1;d.stride=V;d.stream=31;
      d.addr='h900000+256*b;
      for(int j=0;j<V;j++)dram.put(d.addr+j,pf_byte[b]);put_desc(0,b,d);
    end
    mmio(ring_addr(0,0)+16,8);cq(0,0,8);
    for(int epoch=0;epoch<2;epoch++)begin
      for(int b=0;b<8;b++)warm_kernel(0,b,0,(4<<15)|(b<<3),0,1024);
      warm_kernel(7,0,0,0,0,1);
      warm_kernel(1,0,0,0,96,1);warm_kernel(2,0,0,0,96,T*8);
      warm_kernel(3,0,0,epoch?12:8,320,TOKENS);
      warm_kernel(8,0,0,0,320+4*T+7,TOKENS);
      if(epoch==0)begin
        mmio('h2800,7);mmio('h2808,1);mmio('h2840,1<<12);
        d='0;d.opcode=BG_WEIGHT_LOAD;d.addr='h1b00000;d.count=700;d.stride=V;d.bank=12;d.row=16;d.row_step=1;
        d.stream=31;d.ext={64'd200000,64'd0,64'd3,64'd7};d.dep_id='h8c;d.signal_id='hb0;
        for(int j=0;j<700*V;j++)dram.put(d.addr+j,pat(d.addr+j));put_desc(1,0,d);
        d.opcode=DIRECT_STORE;d.addr='h3b00000;d.dep_id='hb0;d.signal_id=0;put_desc(1,1,d);mmio(ring_addr(0,1)+16,2);
        first=cycle;r0=rb;w0=wb;
      end
      publish_images();
      if(epoch==0)begin wait(pf_computes!=0);mmio('h4000,1<<12);end
      wait(pf_output[T-1]==TOKENS*(epoch+1));if(!epoch)begin first_out=cycle;next_segment();end
    end
    cq(0,1,2);last=cycle;
    foreach(pf_output[t])if(pf_output[t]!=2*TOKENS)$fatal(1,"partial output column %d",t);
    if(pf_computes!=2*TOKENS||!pf_bg||pf_shadow||!ev[48]||iso!=0)$fatal(1,"prefill missing compute/BG overlap or unexpected concurrent instruction write");
    for(int j=0;j<700*V;j++)if(dram.getb('h3b00000+j)!==pat('h1b00000+j))$fatal(1,"prefill background weight byte %d",j);
    latency.sort();n=latency.size();if(n==0)$fatal(1,"no physical program AR");
    $display("PREFILL_METRICS M=%0d T=%0d tokens=%0d FP32_checked=%0d phase0_end=%0d cycles=%0d DDR_R_B=%0d DDR_W_B=%0d I_AR_RLAST_P95=%0d P99=%0d BG_overlap_issues=%0d shadow_writes=%0d",M,T,2*TOKENS,16*T*TOKENS,first_out,last-first,rb-r0,wb-w0,latency[(95*n+99)/100-1],latency[(99*n+99)/100-1],pf_bg,pf_shadow);
    $display("PASS scope=DMA_boundary case=W3_PREFILL M=%0d T=%0d checked_real_MXM_results",M,T);
  endtask
  task automatic steady_load();
    localparam int N=960,WIN=1024;
    int src,dst,b,c0,n,r0,r1,idles,edge_rets;longint unsigned rbytes0,wbytes0;bit hot;d_desc_t d;
    for(int c=0;c<M;c++)begin
      config_ring(0,c);c0=dbase(M,c);n=dcontexts(M,c);
      for(int j=0;j<n;j++)begin
        b=c0+j;src='h1000000+b*'h10000+(b%2)*256;dst=src+'h2000000;
        for(int k=0;k<N*V;k++)dram.put(src+k,pat(src+k));
        dram.put(dst-1,'h56);dram.put(dst+N*V,'h96);
        d='0;d.hem=c>=M/2;d.stream=5'(32-waves(M)+b%waves(M));d.bank=7'(b%waves(M));
        d.row=16;d.row_step=1;d.count=N;d.stride=V;d.addr=src;d.opcode=DIRECT_LOAD;
        for(int k=0;k<64;k++)dram.put(ring_base(0,c)+64*j+k,d[8*k+:8]);
        d.opcode=DIRECT_STORE;d.addr=dst;
        for(int k=0;k<64;k++)dram.put(ring_base(0,c)+64*(n+j)+k,d[8*k+:8]);
      end
    end
    for(int c=0;c<M;c++)mmio(ring_addr(0,c)+16,dcontexts(M,c));
    do begin @(negedge clk);hot=1;foreach(context_ret[j])hot&=context_ret[j]>=8;end while(!hot);
    r0=ret_total;rbytes0=rb;wbytes0=wb;idles=0;edge_rets=r0;
    repeat(WIN)begin @(negedge clk);if(ret_total==edge_rets)idles++;edge_rets=ret_total;end r1=ret_total;
    if(wb!=wbytes0)$fatal(1,"write traffic in LOAD measurement");
    $display("W2_STEADY M=%0d T=%0d cycles=%0d DDRread_B=%0d native_commit_B=%0d useful_GBps=%f",
      M,T,WIN,rb-rbytes0,(r1-r0)*V,(r1-r0)*V/(2.0*WIN));
    $display("W2_NATIVE idle_commit_edges=%0d/%0d actual_stream_retire_counts=%p",idles,WIN,context_ret);
    for(int c=0;c<M;c++)cq(0,c,dcontexts(M,c));
    for(int c=0;c<M;c++)mmio(ring_addr(0,c)+16,2*dcontexts(M,c));
    for(int c=0;c<M;c++)cq(0,c,2*dcontexts(M,c));
    for(int j=0;j<NW;j++)begin
      src='h1000000+j*'h10000+(j%2)*256;dst=src+'h2000000;
      for(int k=0;k<N*V;k++)if(dram.getb(dst+k)!==pat(src+k))$fatal(1,"W2 bank=%d byte=%d",j,k);
      if(dram.getb(dst-1)!=='h56||dram.getb(dst+N*V)!=='h96)$fatal(1,"W2 page guard");
    end
    if(ret_total!=2*NW*N||(V==16&&split_seen!=='1))$fatal(1,"W2 missing native retire or dual write");
    if(100*(r1-r0)*V<(M==4?4096:4352)*2*WIN)$fatal(1,"W2 steady native throughput below spec");
    $display("PASS scope=DMA_boundary case=W2 M=%0d T=%0d checked_bytes=%0d",M,T,N*NW*V);
  endtask
  task automatic ordered_load();
    localparam int N=32,S=32-waves(M);
    int src,dst;logic [31:0] n;d_desc_t d;
    config_ring(0,0);streams[0][S]=0;
    for(int k=0;k<3;k++)begin
      src='h1400000+k*'h10000;dst=src+'h2000000;
      for(int j=0;j<N*V;j++)dram.put(src+j,pat(src+j));
      d='0;d.bank=7'(k);d.stream=5'(S+(k==1));d.row=11;d.row_step=1;d.stride=V;d.count=N;
      d.opcode=DIRECT_LOAD;d.addr=64'(src);d.signal_id=8'ha8+8'(k);put_desc(0,k,d);
      d.opcode=DIRECT_STORE;d.addr=64'(dst);d.signal_id=0;put_desc(0,k+3,d);
    end
    mmio(ring_addr(0,0)+16,3);
    while(context_ret[1]<N)@(negedge clk);
    read_csr(ring_addr(0,0)+20,n);
    if(n!=0||ev[42:40]!=0||context_ret[0]!=0)$fatal(1,"younger completed bank published out of order or blocked head stream replaced");
    streams[0][S]=1;
    while(!ev[40])@(negedge clk);
    if(ev[42:41]!=0)$fatal(1,"several descriptor retirements collapsed");
    while(!ev[41])@(negedge clk);if(ev[42])$fatal(1,"same stream reuse bypassed retirement");
    cq(0,0,3);if(!ev[42])$fatal(1,"third context did not retire");
    mmio(ring_addr(0,0)+16,6);cq(0,0,6);
    for(int k=0;k<3;k++)for(int j=0;j<N*V;j++)
      if(dram.getb('h3400000+k*'h10000+j)!==pat('h1400000+k*'h10000+j))$fatal(1,"context ownership data k=%d byte=%d",k,j);
    $display("PASS scope=DMA_boundary case=D_ORDER M=%0d T=%0d younger_ret=%0d blocked_head_CQ=0 in_order=3",M,T,N);
  endtask
  task automatic recover_loader();
    logic [31:0] ff,hold_ff;int n;
    config_ring(1,0);config_ring(0,0);goal_vec=64;data_pair(0,0,goal_vec);
    image(0,0,0,0);begin i_desc_t x;for(int j=0;j<32;j++)x[j*8+:8]=dram.getb(ring_base(1,0)+j);
      x.hem=1;for(int j=0;j<32;j++)dram.put(ring_base(1,0)+j,x[8*j+:8]);end
    n=ireqs;mmio(ring_addr(0,0)+16,2);mmio(ring_addr(1,0)+16,2);cq(1,0,2,2);
    read_csr('h28,ff);if(!ff[31]||ff[21:18]!=0||ff[17:10]!=bank_id(0)||ff[5:0]!=PROGRAM_FAULT_ROUTE||ireqs!=n)$fatal(1,"fault attribution/no-AR %h",ff);
    read_csr('h28,hold_ff);if(ff!==hold_ff)$fatal(1,"unstable first fault");
    mmio('h20,1,2);mmio('h20,2);
    image(0,2,0,0);poison_addr='h400fe0;poison=1;mmio(ring_addr(1,0)+16,4);cq(1,0,4,4);
    read_csr('h28,ff);if(!ff[31]||ff[5:0]!=PROGRAM_FAULT_DMA_RESPONSE||iso!=0)$fatal(1,"DDR error containment %h",ff);
    poison=0;mmio('h20,2);image(0,4,0,0);dram.put('h400ff3+11,8'h80);
    mmio(ring_addr(1,0)+16,6);wait(dut.first_fault.valid);mmio('h20,1,2);wait(dut.prog_quiet);mmio('h20,2);
    image(0,6,0,0);mmio(ring_addr(1,0)+16,8);start_segment();check_image(0,0);
    cq(0,0,2);check_data(0,0,goal_vec);
    $display("PASS scope=DMA_boundary case=I_RECOVERY M=%0d T=%0d route/ddr/decode/reload",M,T);
  endtask
  task automatic test_data_errors();
    int nv,src,dst;nv=64;src='h10_0fe0;dst='h80_0ff0+(V==32?16:0);goal_vec=nv;
    for(int c=0;c<2;c++)begin config_ring(0,c);data_pair(c,0,nv);end
    // First returned beat fails on lane 0. Lane 1 must still publish and write back.
    poison=1;poison_addr=src;mmio(ring_addr(0,0)+16,1);mmio(ring_addr(0,1)+16,2);
    cq(0,0,1,1);cq(0,1,2);check_data(1,0,nv);
    if(ev[16]||iso!=0)$fatal(1,"attributable RRESP published or quarantined a port");
    // Ring entry 1 has not been doorbelled. Replace it with the retry LOAD followed by STORE.
    poison=0;data_pair(0,0,nv,1);mmio(ring_addr(0,0)+16,2);cq(0,0,2,1);
    poison_b=1;poison_addr=dst;mmio(ring_addr(0,0)+16,3);cq(0,0,3,2);
    if(ev[24]||iso!=0||b_count[0]==0||b_count[0]!=aw_count[0])$fatal(1,"B error receipt/drain");
    // A failed B does not roll back physical writes and cannot signal success.
    // Repeat a clean full round trip before comparing the final image.
    poison_b=0;mmio('h4008,1<<16);data_pair(0,0,nv,3);mmio(ring_addr(0,0)+16,5);
    cq(0,0,5,2);check_data(0,0,nv);
    $display("PASS scope=DMA_boundary case=DATA_ERR M=%0d T=%0d attributed=2 healthy_lane=1 reload=1",M,T);
  endtask
  initial begin
    int size,first,last,nvec,p95,p99,iw_span;longint unsigned rb0,wb0,rd_span,wr_span;
    logic [31:0] cap;bit use_i,use_d,indexed,pure_read,w5;
    if(!$value$plusargs("CASE=%s",testname))testname="W1";
    if(HOL_VARIANT>=0)testname=HOL_VARIANT==1?"W5":"W5_REF";
    if(!(testname inside {"FU_LUT_COLLISION","FU_DIAG","FU_LOCAL","W1","W2","W3","W3_PREFILL","W4_INDEX","W5","W5_REF","P_PLANE","DATA_ERR","D_ORDER","I_RECOVERY","QCTL","P_PAIR","W4","W4_PAR"}))$fatal(1,"unknown case %s",testname);
    peer_test=testname=="P_PLANE";
    w5=testname inside {"W5","W5_REF"};use_i=testname inside {"W1","W3"}||w5;use_d=testname!="W1";indexed=testname=="W4_INDEX";
    pure_read=testname=="W2";nvec=indexed?512/V:w5?384:256;goal_vec=nvec;
    ctl='0;ctl.br=1;ctl.rr=1;inj=0;poison=0;poison_b=0;poison_addr=0;
    banks='1;streams='1;repeat(5)@(negedge clk);rst=1;
    read_csr(0,cap);if(cap!=={2'b0,ARM,1'b0,4'd1,4'(waves(M)),4'(NI),4'(M),4'(M-md0(M)),4'(md0(M)),4'(M)})
      $fatal(1,"capability %h",cap);
    if(NODE>=0)begin pair_node();wait(1'b0);end
    read_csr(4,cap);if(cap!==32'(ARM?STEADY:AUTO_MODE))$fatal(1,"product reset MODE=%h",cap);
    if(testname=="FU_DIAG")begin local_diagonal();$finish;end
    if(testname inside {"FU_LOCAL","FU_LUT_COLLISION"})begin local_fus();$finish;end
    if(testname=="W3_PREFILL")begin prefill();$finish;end
    if(testname=="W4")begin test_weight();$finish;end
    if(testname=="W4_PAR")begin parallel_weights();$finish;end
    if(testname=="QCTL")begin test_qctl();$finish;end
    if(peer_test)begin test_peer_plane();$finish;end
    if(testname=="W2")begin steady_load();$finish;end
    if(testname=="D_ORDER")begin ordered_load();$finish;end
    if(testname=="I_RECOVERY")begin recover_loader();$finish;end
    if(testname=="DATA_ERR")begin test_data_errors();$finish;end
    if(use_i)for(int c=0;c<NI;c++)begin config_ring(1,c);image(c,0,0,wide_lane(c));end
    if(use_d)for(int c=0;c<M;c++)begin config_ring(0,c);data_pair(c,indexed,nvec);end
    if(testname=="W3")begin
      d_desc_t x;
      mmio('h2800,7);mmio('h2808,1);mmio('h2840,1<<12);
      x='0;x.opcode=BG_WEIGHT_LOAD;x.addr='h1b00000;x.count=384;x.stride=V;x.row=5;x.row_step=1;
      x.stream=31;x.bank=12;x.ext={64'd200000,64'd0,64'd3,64'd7};x.dep_id='h80;x.signal_id='hb0;
      put_desc(0,2,x);for(int j=0;j<384*V;j++)dram.put(x.addr+j,pat(x.addr+j));
      x.opcode=DIRECT_STORE;x.addr='h3b00000;x.dep_id='hb0;x.signal_id='hb1;put_desc(0,3,x);
    end
    if(w5)begin streams='0;@(negedge clk);inj[0]=1;@(negedge clk);inj=0;
      // Fault enters the DDR model's R register first. Sample after the DUT's RID edge.
      @(negedge clk);
      if(iso!==M'(1))$fatal(1,"single port quarantine");end
    if(indexed)mmio('h10,1);
    @(negedge clk);first=cycle;rb0=rb;wb0=wb;
    if(use_d)for(int c=0;c<M;c++)mmio(ring_addr(0,c)+16,(testname=="W3"&&c==0)?4:(pure_read?1:2));
    if(use_i)for(int c=0;c<NI;c++)mmio(ring_addr(1,c)+16,2);
    if(testname=="W3")mmio(4,BOOT);
    if(w5)begin
      @(negedge clk);hol_window=1;hol_start=cycle;streams=testname=="W5"?'0:'1;
      repeat(1000)@(negedge clk);hol_window=0;
      if(ireqs==0||iwbeats==0||dreqs==0||(testname=="W5"&&ev[16+:M]!=0))$fatal(1,"HOL/lease");
      streams='1;
      $display("HOL_PRODUCT case=%s start=%0d physical_edges=%0d I_R_on_reserved=%0d",testname,hol_start,hol_edges,ireserved_window);
      if(hol_edges!=1000||ireserved_window==0)$fatal(1,"empty product I baseline during exact window");
    end
    if(use_i)begin
      for(int c=0;c<NI;c++)cq(1,c,2);
      start_segment();
      for(int c=0;c<NI;c++)check_image(c,0);
      if(testname inside {"W1","W3"})begin
        next_segment();
        for(int c=0;c<NI;c++)begin image(c,2,1,wide_lane(c));mmio(ring_addr(1,c)+16,4);end
        for(int c=0;c<NI;c++)cq(1,c,4);
        start_segment();for(int c=0;c<NI;c++)check_image(c,1);
      end
    end
    if(use_d)for(int c=0;c<M;c++)cq(0,c,(testname=="W3"&&c==0)?4:(pure_read?1:2));
    @(negedge clk);last=cycle;rd_span=rb-rb0;wr_span=wb-wb0;iw_span=iwbeats?iw_last-iw_first+1:0;
    latency.sort();size=latency.size();
    p95=size?latency[(95*size+99)/100-1]:0;p99=size?latency[(99*size+99)/100-1]:0;
    // W2 measures pure LOAD. Retire and cross-check through a real STORE outside the window.
    if(pure_read)begin
      if(wr_span!=0)$fatal(1,"W2 issued writes inside read-only window");
      for(int c=0;c<M;c++)mmio(ring_addr(0,c)+16,2);
      for(int c=0;c<M;c++)cq(0,c,2);
    end
    if(use_d)for(int c=0;c<M;c++)check_data(c,indexed,nvec);
    if(testname=="W3")begin
      if(!mode_checked||!bg_overlap||ev[49:48]!==2'b11)$fatal(1,"missing live mode switch or concurrent weight LOAD / actual MEM program");
      for(int j=0;j<384*V;j++)if(dram.getb('h3b00000+j)!==pat('h1b00000+j))$fatal(1,"mixed background page byte %d",j);
    end
    if(indexed&&!saw_index)$fatal(1,"no AR at device-indexed offset");
    if(use_i)repeat(3*T+8)@(negedge clk);
    if(use_i && ({dut.half_frontend_fault,dut.half_conflict,dut.mxm_fault_o,dut.mem_fault_o}!=='0))$fatal(1,"FU execution/route fault frontend=%h SR=%h MXM=%h MEM=%h schedule=%0d",dut.half_frontend_fault,dut.half_conflict,dut.mxm_fault_o,dut.mem_fault_o,dut.schedule_cycle);
    $display("PASS scope=DMA_boundary case=%s M=%0d T=%0d span=%0d cycles useful_GBps=%f instruction_AR_RLAST_samples=%0d p95=%0d p99=%0d reads_B=%0d writes_B=%0d",
      testname,M,T,last-first,((use_i?(image_bytes.sum())*((testname inside {"W1","W3"})?2:1):0)+(use_d?(pure_read?1:2)*M*nvec*V:0)+(testname=="W3"?2*384*V:0))/(2.0*(last-first)),
      size,p95,p99,rd_span,wr_span);
    if(testname=="W1")begin
      if(cold_begin<0||cold_end<=cold_begin||cold_wr==0)$fatal(1,"cold measurement incomplete");
      $display("COLD_LOAD cycles=%0d image_B=%0d useful_GBps=%f relay_input_stall_pct=%f",cold_end-cold_begin+1,image_bytes.sum(),image_bytes.sum()/(2.0*(cold_end-cold_begin+1)),100.0*cold_stall/(cold_stall+cold_wr));
    end
    if(use_i)$display("I_WINDOW first_to_last_write_cycles=%0d payload_bytes=%0d",iw_span,(image_bytes.sum())*((testname inside {"W1","W3"})?2:1));
    if(HOL_VARIANT>=0)begin node_done=1;wait(1'b0);end
    $finish;
  end
`ifdef MIU_FSDB
  initial begin
    int start,stop;string f;
    if(NODE<0&&HOL_VARIANT<0&&$value$plusargs("FSDB=%s",f))begin
      if(!$value$plusargs("FROM=%d",start)||!$value$plusargs("UNTIL=%d",stop)||start<0||stop<=start)$fatal(1,"FSDB interval");
      repeat(start)@(posedge clk);$fsdbDumpfile(f);$fsdbDumpvars(0,dut);
      repeat(stop-start)@(posedge clk);$fsdbDumpoff;
    end
  end
`endif
endmodule

// Differential experiment: identical product geometry, images, faulted port,
 // seeded DDR timing and doorbells. Change just the D consumer's window.
module miu_hol_pair_tb #(parameter int M=6,T=4,parameter bit ARM=0);
  wire a_done,b_done;
  miu_system_tb #(.M(M),.T(T),.ARM(ARM),.HOL_VARIANT(0)) a(.link_v(1'b0),.link_r(1'b0),.link_d('0),.out_v(),.out_r(),.out_d(),.node_done(a_done));
  miu_system_tb #(.M(M),.T(T),.ARM(ARM),.HOL_VARIANT(1)) b(.link_v(1'b0),.link_r(1'b0),.link_d('0),.out_v(),.out_r(),.out_d(),.node_done(b_done));
  initial begin
    wait(a_done&&b_done);
    if(a.hol_start!=b.hol_start||a.hol_edges!=1000||b.hol_edges!=1000||b.ireserved_window<a.ireserved_window)
      $fatal(1,"product D stall reduced guaranteed I service: baseline=%d stalled=%d",a.ireserved_window,b.ireserved_window);
    $display("PASS scope=DMA_boundary case=W5_COMPARE M=%0d T=%0d baseline_beats=%0d stalled_beats=%0d",M,T,a.ireserved_window,b.ireserved_window);$finish;
  end
`ifdef MIU_FSDB
  initial begin string f;int s,e;if($value$plusargs("FSDB=%s",f))begin
    if(!$value$plusargs("FROM=%d",s)||!$value$plusargs("UNTIL=%d",e)||s<0||s>=e)$fatal(1,"FSDB window");
    repeat(s)@(posedge a.clk);$fsdbDumpfile(f);$fsdbDumpvars(0,miu_hol_pair_tb);
    repeat(e-s)@(posedge a.clk);$fsdbDumpoff;
  end end
`endif
endmodule

module miu_peer_pair_tb #(parameter int M=6,T=4,parameter bit ARM=0);
  wire va,ra,vb,rb,done_a,done_b;wire [T*64-1:0] ab,ba;
  miu_system_tb #(.M(M),.T(T),.ARM(ARM),.NODE(0)) a(.link_v(vb),.link_d(ba),.link_r(rb),.out_v(va),.out_r(ra),.out_d(ab),.node_done(done_a));
  miu_system_tb #(.M(M),.T(T),.ARM(ARM),.NODE(1)) b(.link_v(va),.link_d(ab),.link_r(ra),.out_v(vb),.out_r(rb),.out_d(ba),.node_done(done_b));
`ifdef MIU_FSDB
  initial begin
    string f;int first,last;
    if($value$plusargs("FSDB=%s",f))begin
      if(!$value$plusargs("FROM=%d",first)||!$value$plusargs("UNTIL=%d",last)||first<0||first>=last)$fatal(1,"FSDB window");
      repeat(first)@(posedge a.clk);$fsdbDumpfile(f);$fsdbDumpvars(0,miu_peer_pair_tb);
      repeat(last-first)@(posedge a.clk);$fsdbDumpoff;
    end
  end
`endif
  initial begin wait(done_a&&done_b);$display("PASS scope=DMA_boundary case=P_PAIR M=%0d T=%0d two physical product tops",M,T);$finish;end
endmodule
