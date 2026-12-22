module qctl_dist_tb;
  import lpu_qctl_pkg::*;
  logic clk=0,rst=0,cfg=1,run=0,pv=0,lv=0,clr=0;
  always #5 clk=~clk;
  logic [7:0] q;logic [8:0] addr;logic [4:0] len;logic [95:0] data;
  logic [227:0] mask;logic [31:0] tag;logic offer=0;
  wire pr,lr,prime,done,fault;
  wire [227:0] active,notify,retired,ce,sync_ready;
  wire [7:0] code;
  wire [7295:0] cycle_bus;
  qctl_fixture dut(.clk_i(clk),.rst_ni(rst),.clear_i(clr),.run_i(run),.load_mode_i(cfg),
    .partition_valid_i(pv),.partition_ready_o(pr),.partition_queue_i(q),.partition_base_i(addr),.partition_count_i(len),
    .partition_generation_i(64'd7),.load_valid_i(lv),.load_ready_o(lr),.load_address_i(addr),.load_data_i(data),
    .event_valid_i(offer),.event_tag_i(tag),.event_mask_i(mask),.event_generation_i(64'd7),.event_phase_i(1'b1),
    .receipt_ready_i(1'b1),.sync_valid_i('1),.sync_ready_o(sync_ready),.notify_ready_i('1),.notify_valid_o(notify),
    .mem_packet_retired_i('0),.queue_active_o(active),.done_o(retired),.scheduler_enable_o(ce),
    .all_primed_o(prime),.all_done_o(done),.queue_cycle_o(cycle_bus),.fault_o(fault),.fault_code_o(code));
  task automatic part(int id,base,count);
    q=id;addr=base;len=count;pv=1;do @(posedge clk);while(!pr);@(negedge clk);pv=0;
  endtask
  task automatic rec(int base,cyc,op,operand);
    addr=base;data=qctl_pack_record(cyc,4'(op),operand);lv=1;
    do @(posedge clk);while(!lr);@(negedge clk);lv=0;
  endtask
  task automatic reset_epoch;
    run=0;clr=1;@(negedge clk);clr=0;cfg=1;mask=0;
  endtask
  int ack_count=0,barriers=0;
  bit check_barrier=0;
  always @(posedge clk)if(rst&&!clr)begin
    if(|dut.fire)ack_count+=$countones(dut.fire);
    if(check_barrier&&run)begin
      if(|sync_ready)$fatal(1,"external release enabled in barrier mode");
      if(dut.ctl.winner!=255)begin
        if(dut.ctl.winner!=(barriers==0?1:107)||!notify[dut.ctl.winner])$fatal(1,"wrong notify winner");
        $display("TRACE round=%0d winner=%0d",barriers,dut.ctl.winner);
        barriers++;
      end
    end
  end
  initial begin
    repeat(4)@(negedge clk);rst=1;
    // All 4 physical record inputs write the owning queue in the same cycle.
    for(int i=0;i<4;i++)begin
      part((i/2)*104+i%2,i,1);
      dut.qaddr[i]=i;dut.qid[i]=q;
      dut.qdata[i]=qctl_pack_record(0,QCTL_OPCODE_WAIT_EVENT,100+i);
    end
    dut.qwrite='1;dut.qlast='1;@(posedge clk);
    if(dut.wrote!==4'hf)$fatal(1,"four physical record writes not accepted");
    @(negedge clk);dut.qwrite=0;
    for(int i=4;i<24;i++)begin
      part(8*i+7,i,1);rec(i,0,QCTL_OPCODE_WAIT_EVENT,100+i);
    end
    for(int i=0;i<24;i++)begin
      mask=0;mask[i<4?(i/2)*104+i%2:8*i+7]=1;
      dut.producer=i;dut.signal_num=i;tag=100+i;dut.bind_route=1;
      dut.complete_id[i]=8'h80+i;
      @(negedge clk);dut.bind_route=0;
    end
    cfg=0;dut.reserve_valid='1;@(negedge clk);dut.reserve_valid=0;
    dut.complete_valid='1;@(negedge clk);dut.complete_valid=0;
    repeat(4)@(negedge clk);
    if(|retired||!prime||fault)$fatal(1,"early delivery became retirement");
    run=1;
    repeat(18)@(negedge clk);
    if(!done||fault||ack_count!=24||retired!==active)$fatal(1,"24-source delivery fault=%h acks=%0d",code,ack_count);
    $display("TRACE 24 source delivery acks=%0d",ack_count);
    // Q0 and the furthest western station share a producer. The latter
    // does not begin consuming until 23 queue cycles after the first.
    reset_epoch();part(0,0,16);part(207,16,16);part(1,32,1);
    for(int i=0;i<16;i++)begin rec(i,i,7,67);rec(i+16,23+i,7,67);end
    rec(32,0,7,68);mask=1;mask[207]=1;tag=67;
    dut.producer=0;dut.signal_num=0;dut.bind_route=1;@(negedge clk);
    mask=2;tag=68;dut.producer=1;dut.signal_num=1;@(negedge clk);dut.bind_route=0;
    cfg=0;dut.reserve_valid=1;
    for(int i=0;i<16;i++)begin
      if(!dut.credit_ready[0])$fatal(1,"early backpressure %0d",i);
      @(negedge clk);dut.complete_valid=1;
    end
    dut.reserve_valid=0;@(negedge clk);dut.complete_valid=0;
    repeat(19)@(negedge clk);
    if(fault||dut.credit_ready[0]||!dut.credit_ready[1]||dut.route_idle||
       dut.u.acked[0]!=16||dut.u.returned[0]!=0)$fatal(1,"delivery ACK spent mailbox credit");
    $display("TRACE 16 accepted, ACK=%0d credit=%0d, 17th held",dut.u.acked[0],dut.u.returned[0]);
    dut.reserve_valid=2;@(negedge clk);dut.reserve_valid=0;dut.complete_valid=2;
    @(negedge clk);dut.complete_valid=0;run=1;
    repeat(21)@(negedge clk);
    if(!retired[0]||!retired[1]||retired[207]||dut.credit_ready[0]||dut.u.returned[1]!=1)
      $fatal(1,"slow branch or unrelated credit");
    repeat(29)@(negedge clk);
    if(!done||fault||!dut.credit_ready[0]||dut.u.returned[0]!=16||ack_count!=57)
      $fatal(1,"multicast/repeated ACK count=%d fault=%h",ack_count,code);
    $display("TRACE fast Q0, unrelated Q1, late Q207; returned=%0d ACK=%0d",dut.u.returned[0],dut.u.acked[0]);
    // An early atomic release cannot own the earlier ordinary WAIT.
    reset_epoch();part(0,0,2);rec(0,0,7,41);rec(1,0,7,42);
    mask=1;tag=41;dut.producer=0;dut.signal_num=0;dut.bind_route=1;
    @(negedge clk);dut.bind_route=0;cfg=0;tag=42;offer=1;
    @(negedge clk);offer=0;run=1;dut.reserve_valid=1;
    @(negedge clk);dut.reserve_valid=0;dut.complete_valid=1;
    @(negedge clk);dut.complete_valid=0;
    wait(dut.fire[0]);@(posedge clk);
    if(dut.ctl.commit||ce[0])$fatal(1,"wrong WAIT owned the head");
    @(negedge clk);wait(dut.ctl.commit);@(posedge clk);
    if(!dut.fire[0]||!ce[0])$fatal(1,"atomic commit");
    repeat(6)@(negedge clk);if(!done||fault||ack_count!=59)$fatal(1,"early offer stalled ordinary WAIT");
    // An actual failed producer must not deliver a successful WAIT.
    reset_epoch();part(0,0,1);rec(0,0,7,41);mask=1;tag=41;dut.bind_route=1;
    @(negedge clk);dut.bind_route=0;cfg=0;run=1;dut.reserve_valid=1;
    @(negedge clk);dut.reserve_valid=0;dut.complete_valid=1;dut.complete_failed=1;
    @(negedge clk);dut.complete_valid=0;dut.complete_failed=0;
    repeat(5)@(negedge clk);if(!fault||code!=8'h23||retired[0]||ack_count!=59)$fatal(1,"failed route");
    reset_epoch();
    // Two notify queues arrive early. Participants reach the first barrier
    // at unequal wall times. Second barrier keeps the same mask.
    part(0,0,2);rec(0,0,3,0);rec(1,1,3,0);
    part(104,2,2);rec(2,3,3,0);rec(3,5,3,0);
    part(1,4,1);rec(4,0,4,0);part(107,5,1);rec(5,0,4,0);
    mask=1;mask[104]=1;dut.bind_barrier=1;@(negedge clk);dut.bind_barrier=0;
    cfg=0;run=1;check_barrier=1;
    repeat(16)@(negedge clk);check_barrier=0;
    if(!done||fault||barriers!=2)$fatal(1,"rounds=%0d error=%h",barriers,code);
    reset_epoch();part(0,0,1);rec(0,0,4,0);
    mask=1;dut.bind_barrier=1;@(negedge clk);dut.bind_barrier=0;
    cfg=0;run=1;repeat(4)@(negedge clk);
    if(!fault||retired[0])$fatal(1,"notifier self deadlock unreported");
    reset_epoch();part(0,0,1);
    dut.qwrite=1;dut.qaddr[0]=1;@(posedge clk);
    if(dut.wrote[0])$fatal(1,"out-of-partition write");
    @(negedge clk);dut.qwrite=0;
    if(!fault||prime)$fatal(1,"bad record published");
    $display("PASS QCTL 4 I writers, 24 completions, 2 barrier rounds, notifier self-lock, invalid address");$finish;
  end
  initial begin #15000;$fatal(1,"timeout cfg=%b q=%0d addr=%0d fault=%b code=%h",cfg,q,addr,fault,code);end
endmodule
