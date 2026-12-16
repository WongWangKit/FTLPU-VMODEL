`timescale 1ns/1ps
module unified_qctl_phase_tb;
 import lpu_qctl_pkg::*;
 logic clk_i=0,rst_ni=0,run=0,cfg=0,pv=0,lv=0,ev=0,ack=0;
 always #5 clk_i=~clk_i;
 logic [7:0] q; logic [8:0] addr;logic [95:0] rec;
 wire pr,lr,er,receipt,prime,done,fault; wire [7:0] code;
 wire [227:0] active,waits,ce;wire [7295:0] cycles;
 logic [227:0] mask;logic [63:0] igen=17;
 wire [63:0] stamp,gen;wire [31:0] tag;
 qctl_fixture dut(.clk_i,.rst_ni,.clear_i(1'b0),.run_i(run),.load_mode_i(cfg),
  .partition_valid_i(pv),.partition_ready_o(pr),.partition_queue_i(q),.partition_base_i(addr),.partition_count_i(5'd1),.partition_generation_i(64'd17),
  .load_valid_i(lv),.load_ready_o(lr),.load_address_i(addr),.load_data_i(rec),
  .event_valid_i(ev),.event_ready_o(er),.event_tag_i(32'd37),.event_mask_i(mask),.event_generation_i(igen),.event_phase_i(1'b1),
  .receipt_valid_o(receipt),.receipt_ready_i(ack),.receipt_cycle_o(stamp),.receipt_generation_o(gen),.receipt_tag_o(tag),
  .sync_valid_i('0),.notify_ready_i('1),.mem_packet_retired_i('0),.queue_active_o(active),.wait_event_blocked_o(waits),
  .queue_cycle_o(cycles),.scheduler_enable_o(ce),.all_primed_o(prime),.all_done_o(done),.fault_o(fault),.fault_code_o(code));
 integer wall=0;always @(posedge clk_i)begin wall++;if(wall>500 || fault)$fatal(1,"wall=%d fault=%h",wall,code);end
 task automatic part(input int id,base,cycle);
   @(negedge clk_i);q=id;addr=base;pv=1;do @(posedge clk_i);while(!pr);
   @(negedge clk_i);pv=0;lv=1;rec=qctl_pack_record(cycle,QCTL_OPCODE_WAIT_EVENT,37);
   do @(posedge clk_i);while(!lr);@(negedge clk_i);lv=0;
 endtask
 task automatic send(input int g);
   @(negedge clk_i);igen=g;ev=1;do @(posedge clk_i);while(!er);@(negedge clk_i);ev=0;
 endtask
 initial begin logic [63:0] saved;mask='0;repeat(3)@(negedge clk_i);rst_ni=1;cfg=1;
   part(0,0,0);mask[0]=1;
   for(int i=220;i<=227;i++)begin part(i,i-219,i-219);mask[i]=1;end
   cfg=0;wait(prime && active==mask);send(16);send(17);run=1;
   do begin @(negedge clk_i);
     if((waits & mask)!=mask && |(ce & waits & mask))$fatal(1,"partial release");
     if(receipt)$fatal(1,"early receipt");
   end while((waits & mask)!=mask);
   if(|(ce & mask))$fatal(1,"release before registered commit");
   @(negedge clk_i);
   if((ce & mask)!==mask)$fatal(1,"release edges differ ce=%h",ce);
   $display("TRACE phase edge=%0d participants=%h wait=%h ce=%h",wall+1,mask,waits,ce);
   @(negedge clk_i);saved=stamp;
   repeat(4)begin if(!receipt || stamp!==saved || gen!=17 || tag!=37 || done)$fatal(1,"receipt retention");@(negedge clk_i);end
   ack=1;@(negedge clk_i);if(!done || receipt)$fatal(1,"ACK");
   $display("PASS distributed QCTL 228 all eight extension queues, MEM same-edge release, stale and ACK; receipt=%0d",saved);$finish;
 end
endmodule
