// Real 228-queue regional subsystem. An ordinary multicast is consumed
// independently; a NOTIFY, SYNC and MEM_PACKET must hold only the local clock.
module unified_qctl_packet_tb;
 import lpu_qctl_pkg::*;
 logic clk=0,rst=0,cfg=1,run=0,pv=0,lv=0,ev=0;
 logic [7:0] q;logic [8:0] addr;logic [4:0] count;logic [95:0] data;
 logic [227:0] mask='0,sync='0,notify_ready='0,ret='0;
 wire pr,lr,er,prime,all_done,fault,receipt;
 wire [227:0] active,waits,notify,packet,srdy,done,ce;
 wire [228*32-1:0] ord,cy;
 always #5 clk=~clk;
 lpu_qctl_global_subsystem dut(.clk_i(clk),.rst_ni(rst),.clear_i(1'b0),.load_mode_i(cfg),.run_i(run),
 .partition_valid_i(pv),.partition_ready_o(pr),.partition_queue_i(q),.partition_base_i(addr),.partition_count_i(count),.partition_generation_i(64'd7),
 .load_valid_i(lv),.load_ready_o(lr),.load_address_i(addr),.load_data_i(data),
 .event_valid_i(ev),.event_ready_o(er),.event_tag_i(32'd55),.event_mask_i(mask),.event_generation_i(64'd7),.event_phase_i(1'b0),
 .receipt_valid_o(receipt),.receipt_ready_i(1'b0),.sync_valid_i(sync),.sync_ready_o(srdy),.notify_valid_o(notify),.notify_ready_i(notify_ready),
 .mem_packet_valid_o(packet),.mem_packet_ordinal_o(ord),.mem_packet_retired_i(ret),.queue_active_o(active),.queue_cycle_o(cy),.scheduler_enable_o(ce),
 .wait_event_blocked_o(waits),.done_o(done),.all_primed_o(prime),.all_done_o(all_done),.fault_o(fault));
 task part(int n,b,k);q=n;addr=b;count=k;pv=1;do @(posedge clk);while(!pr);@(negedge clk);pv=0;endtask
 task rec(int a,c,o,v);addr=a;data=qctl_pack_record(c,4'(o),v);lv=1;do @(posedge clk);while(!lr);@(negedge clk);lv=0;endtask
 always @(posedge clk)if(rst && (fault || receipt))$fatal(1,"ordinary multicast fault or spurious phase receipt");
 initial begin
  repeat(4)@(negedge clk);rst=1;part(0,0,4);part(104,4,1);
  rec(0,0,QCTL_OPCODE_WAIT_EVENT,55);rec(1,1,QCTL_OPCODE_NOTIFY,0);rec(2,2,QCTL_OPCODE_SYNC,0);rec(3,3,QCTL_OPCODE_MEM_PACKET,9);
  rec(4,12,QCTL_OPCODE_WAIT_EVENT,55);cfg=0;wait(active[0]&&active[104]&&prime);@(negedge clk);run=1;
  wait(waits[0]);@(negedge clk);mask[0]=1;mask[104]=1;ev=1;do @(posedge clk);while(!er);@(negedge clk);ev=0;
  wait(notify[0]);if(done[104])$fatal(1,"late multicast target retired early");
  repeat(20)begin @(negedge clk);if(!notify[0] || cy[31:0]!=1 || ce[0])$fatal(1,"NOTIFY advance without sink");end
  if(!done[104])$fatal(1,"second hemisphere did not independently consume token");
  notify_ready[0]=1;@(negedge clk);notify_ready=0;
  wait(cy[31:0]==2);repeat(6)begin @(negedge clk);if(ce[0] || cy[31:0]!=2)$fatal(1,"SYNC advanced without token");end
  sync[0]=1;do @(posedge clk);while(!srdy[0]);@(negedge clk);sync=0;
  wait(packet[0]);ret[1]=1;repeat(8)begin @(negedge clk);if(!packet[0] || cy[31:0]!=3 || ord[31:0]!=9 || all_done)$fatal(1,"wrong retirement or packet metadata");end
  ret=1;@(negedge clk);ret=0;wait(all_done);if(!done[0]||!done[104])$fatal(1,"lost target");
  $display("PASS QCTL 228 ordinary multicast across hemispheres; NOTIFY/SYNC hold local cycles 1/2; MEM_PACKET ordinal 9 waits for selected retirement at cycle 3");$finish;
 end
 initial begin repeat(350)@(posedge clk);$fatal(1,"watchdog q0=%d q104=%d waits=%h",cy[31:0],cy[104*32+:32],waits);end
endmodule
