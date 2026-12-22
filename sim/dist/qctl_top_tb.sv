// Real product path: D0 fills MEM, a tagged synchronized packet reads it
// back, a later same-cycle WAIT releases with a CSR-owned receipt. The
// obsolete unqualified retired input is tied high to catch any bypass.
module qctl_top_tb import lpu_dma_abi_pkg::*,lpu_dma_topology_pkg::*,lpu_qctl_pkg::*;();
  localparam int T=2,C=2*T*32;
  localparam logic [127:0] DATA=128'h18deaace02378dbf70218bb1149e6ffc;
  logic clk=0,rst=0,go=0;
  always #1 clk=~clk;
  lite_in_t ci;lite_out_t co;
  mc_in_t di[16];mc_out_t dout[16];
  window_t win[2];
  logic [1:0] wv=0;wire [1:0] wr;
  logic [4:0] push=0;
  logic [4:0][255:0] pd='0;wire [4:0] ready;
  wire [C-1:0] west;wire [64*C-1:0] wd;
  wire [227:0] packet,waiting,done;
  wire [63:0] events;
  lpu_top #(.T(T),.ENABLE_SOC_ARM_CTRL(1)) dut(
    .clk_i(clk),.rst_ni(rst),.miu_ctrl_i(ci),.miu_ctrl_o(co),.miu_events_o(events),
    .d_axi_i(di),.d_axi_o(dout),.i_arready_i('0),.i_rvalid_i('0),
    .window_i(win),.window_valid_i(wv),.window_ready_o(wr),
    .phase_start_i(go),.generation_i(64'd9),.phase_i(32'd1),
    .push_valid_i(push),.push_lane_i('0),.push_data_i(pd),.push_ready_o(ready),
    .tcm_ready_i('0),.tcm_rvalid_i('0),.peer_link_drained_i('1),
    .peer_rx_valid_i('0),.peer_rx_data_i('0),.peer_tx_ready_i('0),
    .mem_east_edge_data_i('0),.mem_west_edge_data_i('0),
    .mem_east_edge_valid_i('0),.mem_west_edge_valid_i('0),
    .mem_west_edge_valid_o(west),.mem_west_edge_data_o(wd),
    .qctl_sync_valid_i('0),.qctl_notify_ready_i('0),.qctl_mem_packet_retired_i('1),
    .qctl_mem_packet_valid_o(packet),.qctl_wait_event_blocked_o(waiting),.qctl_done_o(done));
  task automatic csr(int a,int v);
    @(negedge clk);ci.wa=a;ci.data=v;ci.av=1;ci.wv=1;
    @(posedge clk);if(!(co.ar&&co.wr))$fatal(1,"CSR stall");
    @(negedge clk);ci.av=0;ci.wv=0;
    do @(posedge clk);while(!co.bv);
    if(co.b!==0)$fatal(1,"CSR %h %h error %b",a,v,co.b);
  endtask
  task automatic record(int addr,op,operand);
    csr('h4154,addr);csr('h4158,0);csr('h415c,op);csr('h4160,operand);csr('h4164,2);
  endtask
  task automatic send(input logic [255:0] word);
    @(negedge clk);push[1]=1;pd[1]=word;
    do @(posedge clk);while(!ready[1]);
    @(negedge clk);push=0;
  endtask
  int cycle,issues,receipts,acks,segments,first_lock,issued,retired,last_commit;
  wire lock=dut.gen_hemisphere[0].u_half.u_mem_subsystem.packet_lock[0];
  wire retire=dut.gen_hemisphere[0].u_half.packet_retired[0];
  wire issue=dut.gen_hemisphere[0].u_half.u_mem_subsystem.bank_valid[0];
  wire [31:0] inst=dut.gen_hemisphere[0].u_half.u_mem_subsystem.bank_inst[31:0];
  wire [1:0] commit=dut.gen_hemisphere[0].u_half.u_mem_subsystem.normal_write_committed[1:0];
  always @(posedge clk)if(rst)begin
    cycle++;
    if(cycle>1000||dut.qctl_fault_o|| |dut.native_fault_o|| |dut.mem_fault_o|| |dut.complete_failed)
      $fatal(1,"cycle=%d qfault=%h packet=%b lock=%b events=%h",cycle,dut.qctl_fault_code_o,packet[0],lock,events);
    if(dout[0].arvalid&&di[0].arready)begin
      if(dout[0].ar.len||dout[0].ar.addr!=4096)$fatal(1,"D0 address");
      di[0].rvalid<=1;di[0].r<='{{128'h0,DATA},dout[0].ar.id,2'd0,1'b1};
    end else if(di[0].rvalid&&dout[0].rready)di[0].rvalid<=0;
    if(commit[1])begin last_commit=cycle;$display("TRACE tile1 committed=%0d",cycle);end
    if(lock&&!first_lock)begin first_lock=cycle;$display("TRACE reserved=%0d",cycle);end
    if(issue&&inst[2:0]==lpu_pkg::MEM_READ)begin
      if(!lock||!packet[0]||inst!==(4<<15|1<<8|19<<3)||last_commit==0)$fatal(1,"read identity");
      issues++;issued=cycle;$display("TRACE packet MEM read=%0d",cycle);
    end
    if(retire)begin
      if(lock||issued==0||cycle<=issued||cycle<first_lock+35)$fatal(1,"reservation/retirement");
      receipts++;retired=cycle;$display("TRACE protocol retire=%0d",cycle);
    end
    if(dut.qctl_fire[0])begin
      if(!acks&&!events[0]||acks==1&&(!retired||cycle<=retired))$fatal(1,"WAIT overtook producer");
      acks++;$display("TRACE WAIT=%0d at=%0d",acks,cycle);
    end
    if(dut.qctl_receipt_valid_o)begin
      if(!dut.mq.receipt_ready||dut.qctl_receipt_generation_o!=9||dut.qctl_receipt_tag_o!=35)
        $fatal(1,"receipt identity");
      $display("TRACE CSR receipt at=%0d R=%0d",cycle,dut.qctl_receipt_cycle_o);
    end
    for(int t=0;t<T;t++)if(west[32*t+19])begin
      if(t!=segments||wd[(32*t+19)*64+:64]!==DATA[64*t+:64])$fatal(1,"SR19 payload tile %d",t);
      segments++;$display("TRACE W19 tile=%0d at=%0d",t,cycle);
    end
  end
  d_desc_t d;
  initial begin
    ci='0;ci.br=1;ci.rr=1;ci.strb=15;
    for(int p=0;p<16;p++)di[p]='0;
    di[0].arready=1;win[1]='0;
    win[0]='{64'd9,32'd1,32'd1,32'd0,32'd500,32'd1,7'd0,4'd0,1'b0,1'b0};
    repeat(8)@(negedge clk);rst=1;repeat(4)@(negedge clk);
    wv=1;@(posedge clk);if(!wr[0])$fatal(1,"window");@(negedge clk);wv=0;
    repeat(3)@(negedge clk);go=1;@(negedge clk);go=0;
    csr('h4168,1);csr('h4120,9);csr('h4150,3<<17);csr('h4164,1);
    record(0,7,31);record(1,8,1);record(2,7,35);
    csr('h4100,1);csr('h4128,31);csr('h4170,4);
    csr('h4180,1<<8);csr('h4184,3|(19<<18));csr('h4188,2<<2);csr('h418c,'h06000022);
    csr('h4190,(4<<15|1<<8|19<<3)<<2);csr('h4194,0);csr('h4198,0);csr('h419c,1);
    csr('h4168,0);
    d='0;d.opcode=DIRECT_LOAD;d.addr=4096;d.count=1;d.row=4;d.row_step=1;
    d.stride=16;d.stream=24;d.signal_id=8'h80;
    send(d[255:0]);send(d[511:256]);wait(events[0]);
    csr('h4168,2);wait(lock);csr('h4128,35);csr('h412c,'h80002400);
    repeat(5)@(negedge clk);
    if(!packet[0]||!lock||issues||receipts||done[0])$fatal(1,"external ACK bypass");
    csr('h41a0,19);wait(events[36]);repeat(6)@(negedge clk);
    if(!done[0]||receipts!=1||issues!=1||segments!=2||acks!=2||dut.u_ctrl.qs.receipts!=1)
      $fatal(1,"incomplete/duplicate packet");
    $display("PASS product D0 -> ordinary WAIT -> synchronized Raw96 packet -> W19 and atomic receipt");$finish;
  end
endmodule
