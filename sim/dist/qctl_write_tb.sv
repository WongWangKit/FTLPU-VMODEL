// T2 full product: measure the latency of a passive west stream, then
// submit a synchronized MEM Write and timed payload at the external pins.
// Check preservation across a rejected stale token using real MEM reads.
module qctl_write_tb import lpu_dma_abi_pkg::*,lpu_dma_topology_pkg::*;();
  localparam int T=2,C=2*T*32;
  localparam logic [127:0] DATA=128'h98deaace02378dbf50218bb1149e6ffc;
  localparam int ROW=27, TAG=19, DELAY=48;
  logic clk=0,rst=0;
  always #1 clk=~clk;
  lite_in_t ci;lite_out_t co;
  mc_in_t di[16];
  window_t win[2];
  wire [C-1:0] west;wire [64*C-1:0] wd;
  logic [C-1:0] input_valid='0;
  logic [64*C-1:0] payload='0;
  wire [227:0] packet,done;
  wire fault;
  wire [7:0] code,qid;
  wire [227:0][31:0] ordinal;
  lpu_top #(.T(T),.ENABLE_SOC_ARM_CTRL(1)) dut(
    .clk_i(clk),.rst_ni(rst),.miu_ctrl_i(ci),.miu_ctrl_o(co),
    .d_axi_i(di),.i_arready_i('0),.i_rvalid_i('0),
    .window_i(win),.window_valid_i('0),.phase_start_i(1'b0),.generation_i('0),.phase_i('0),
    .push_valid_i('0),.push_lane_i('0),.push_data_i('0),
    .tcm_ready_i('0),.tcm_rvalid_i('0),.peer_link_drained_i('1),
    .peer_rx_valid_i('0),.peer_rx_data_i('0),.peer_tx_ready_i('0),
    .mem_east_edge_data_i('0),.mem_west_edge_data_i(payload),
    .mem_east_edge_valid_i('0),.mem_west_edge_valid_i(input_valid),
    .mem_west_edge_valid_o(west),.mem_west_edge_data_o(wd),
    .qctl_sync_valid_i('0),.qctl_notify_ready_i('0),.qctl_mem_packet_retired_i('1),
    .qctl_mem_packet_valid_o(packet),.qctl_mem_packet_ordinal_o(ordinal),.qctl_done_o(done),
    .qctl_fault_o(fault),.qctl_fault_code_o(code),.qctl_fault_qid_o(qid));
  task automatic csr(int a,int v);
    @(negedge clk);ci.wa=a;ci.data=v;ci.av=1;ci.wv=1;
    @(posedge clk);if(!(co.ar&&co.wr))$fatal(1,"CSR stall");
    @(negedge clk);ci.av=0;ci.wv=0;
    do @(posedge clk);while(!co.bv);
    if(co.b!==0)$fatal(1,"CSR %h %h error %b",a,v,co.b);
  endtask
  task automatic record(int index,int tag,bit wr);
    csr('h4154,index-1);csr('h4158,0);csr('h415c,8);csr('h4160,index);csr('h4164,2);
    csr('h4180,index<<8);csr('h4184,3|(tag<<18));csr('h4188,wr?DELAY<<2:0);
    csr('h418c,wr?'h0600004f:'h0600000f);
    csr('h4190,(ROW<<15|1<<8|(wr?20:19)<<3|wr)<<2);
    csr('h4194,0);csr('h4198,0);csr('h419c,1);
  endtask
  task automatic new_epoch(int epoch,count);
    csr('h4168,1);csr('h4120,epoch);csr('h4150,count<<17);csr('h4164,1);
  endtask
  task automatic launch;
    csr('h4168,0);csr('h4168,2);
  endtask
  int cycle,probe_at,distance,trigger,writes,reads,receipts,segments,commits,last_commit;
  bit negative;
  wire lock=dut.gen_hemisphere[0].u_half.u_mem_subsystem.packet_lock[0];
  wire retire=dut.gen_hemisphere[0].u_half.packet_retired[0];
  wire issue=dut.gen_hemisphere[0].u_half.u_mem_subsystem.bank_valid[0];
  wire [31:0] inst=dut.gen_hemisphere[0].u_half.u_mem_subsystem.bank_inst[31:0];
  wire [207:0] commit=dut.gen_hemisphere[0].u_half.u_mem_subsystem.normal_write_committed;
  wire [2047:0] live=dut.gen_hemisphere[0].u_half.u_mem_subsystem.sr_valid;
  always @(posedge clk)if(rst)begin
    cycle++;
    if(cycle>1500||(!negative&&fault)|| |dut.native_fault_o|| |dut.mem_fault_o||
       |dut.stream_conflict_o|| |dut.complete_failed)
      $fatal(1,"cycle=%d code=%h packet=%b lock=%b mem=%h",cycle,code,packet[0],lock,dut.mem_fault_o);
    if(input_valid[22])probe_at=cycle;
    if(live[(17*T)*32+22])begin
      distance=cycle-probe_at;
      if(distance<=0||distance>=DELAY)$fatal(1,"bad measurement");
      $display("TRACE passive W pin -> col1=%0d cycles",distance);
    end
    if(dut.mq.packet_release&&dut.mq.packet_token==TAG&&!negative)begin
      trigger=cycle;$display("TRACE notify vector0=%0d",trigger);
    end
    if(|commit)begin
      if(negative||commits>=T||commit!==(208'b1<<commits))$fatal(1,"unexpected write %h",commit);
      $display("TRACE committed bank0 tile=%0d cycle=%0d",commits,cycle);
      commits++;last_commit=cycle;
    end
    if(issue)begin
      if(!lock||!packet[0]||negative||inst[29:15]!=ROW)$fatal(1,"unbound access");
      if(inst[2:0]==lpu_pkg::MEM_WRITE)begin
        if(cycle!=trigger+DELAY+1||inst[8:3]!=52||writes)$fatal(1,"write timing or stream");
        writes++;$display("TRACE actual write=%0d",cycle);
      end else if(inst[2:0]==lpu_pkg::MEM_READ)begin
        if(inst[8:3]!=51||receipts==0||commits!=2)$fatal(1,"read bypassed reservation");
        reads++;$display("TRACE actual read=%0d",cycle);
      end else $fatal(1,"unexpected opcode");
    end
    if(retire)begin
      if(negative||lock||last_commit==0||cycle<=last_commit)$fatal(1,"early or false receipt");
      receipts++;$display("TRACE protocol retire gen=%0d ordinal=%0d cycle=%0d",dut.mq.gen,ordinal[0],cycle);
    end
    for(int t=0;t<T;t++)begin
      if(west[32*t+20])$fatal(1,"write failed to consume payload");
      if(west[32*t+19])begin
        if(negative||t!=segments%2||wd[(32*t+19)*64+:64]!==DATA[64*t+:64])$fatal(1,"readback tile %d",t);
        segments++;$display("TRACE readback tile=%0d cycle=%0d",t,cycle);
      end
    end
  end
  initial begin
    ci='0;ci.br=1;ci.rr=1;ci.strb=15;
    for(int p=0;p<16;p++)di[p]='0;
    win[0]='0;win[1]='0;
    repeat(8)@(negedge clk);rst=1;repeat(4)@(negedge clk);
    input_valid[22]=1;@(negedge clk);input_valid=0;
    wait(distance>0);repeat(8)@(negedge clk);
    new_epoch(9,2);record(1,TAG,1);record(2,TAG+1,0);launch();
    wait(lock);csr('h4180,1<<8);csr('h41a0,TAG);
    wait(trigger!=0);
    do @(negedge clk);while(cycle<trigger+DELAY-distance);
    for(int t=0;t<T;t++)begin
      input_valid='0;input_valid[32*t+20]=1;
      payload[(32*t+20)*64+:64]=DATA[64*t+:64];
      @(negedge clk);
    end
    input_valid='0;
    wait(lock&&ordinal[0]==2);csr('h4180,2<<8);csr('h41a0,TAG+1);
    wait(done[0]);repeat(5)@(negedge clk);
    if(receipts!=2||reads!=1||writes!=1||segments!=2||commits!=2)$fatal(1,"first pair");
    csr('h4168,4);negative=1;
    new_epoch(10,1);record(1,TAG+2,1);launch();wait(lock);
    // Reuse the old sync tag deliberately. The current locked packet
    // must reject it and leave the committed row intact.
    csr('h41a0,TAG);repeat(9)@(negedge clk);
    if(!fault||code!=8'h48||qid!=0||done[0]||receipts!=2)$fatal(1,"wrong tag not isolated");
    $display("TRACE stale tag fault=%h qid=%0d cycle=%0d",code,qid,cycle);
    csr('h4168,4);repeat(4)@(negedge clk);negative=0;
    new_epoch(11,1);record(1,TAG+3,0);launch();wait(lock);csr('h41a0,TAG+3);
    wait(done[0]);repeat(5)@(negedge clk);
    if(receipts!=3||reads!=2||writes!=1||segments!=4||commits!=2)$fatal(1,"recovery");
    $display("PASS synchronized write, tile commits, readback twice, stale tag isolation and clear");$finish;
  end
endmodule
