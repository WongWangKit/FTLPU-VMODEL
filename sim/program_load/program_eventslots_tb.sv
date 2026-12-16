`timescale 1ns/1ps
module program_eventslots_tb;
 // The compatibility port admits one host phase with a held receipt.
 // The 24 independent static routes are stressed by qctl_dist_tb.
 import lpu_qctl_pkg::*;
 bit clk=0,rst=0,clear=0,v=0,ack=0,run=0,pv=0,lv=0,cfg=1;
 always #5 clk=~clk;
 bit [63:0] generation=7,source=7;
 bit [31:0] tag;bit [8:0] addr;
 logic [95:0] data;
 wire ready,rv,idle,fault,pr,lr,prime;
 wire [63:0] stamp,rg;wire [31:0] returned;
 wire [227:0] active;
 qctl_fixture d(.clk_i(clk),.rst_ni(rst),.clear_i(clear),.run_i(run),.load_mode_i(cfg),
   .partition_valid_i(pv),.partition_queue_i(8'd0),.partition_base_i(9'd0),.partition_count_i(5'd2),
   .partition_generation_i(generation),.partition_ready_o(pr),
   .load_valid_i(lv),.load_address_i(addr),.load_data_i(data),.load_ready_o(lr),
   .event_valid_i(v),.event_ready_o(ready),.event_tag_i(tag),.event_generation_i(source),.event_mask_i(228'd1),
   .event_phase_i(1'b1),.sync_valid_i('0),.notify_ready_i('0),.mem_packet_retired_i('0),
   .queue_active_o(active),.receipt_valid_o(rv),.receipt_ready_i(ack),
   .receipt_tag_o(returned),.receipt_generation_o(rg),.receipt_cycle_o(stamp),.all_done_o(idle),
   .all_primed_o(prime),.fault_o(fault));
 task automatic send(input int k);
   @(negedge clk);v=1;tag=k;do @(posedge clk);while(!ready);@(negedge clk);v=0;
 endtask
 task automatic load_pair;
   cfg=1;pv=1;do @(posedge clk);while(!pr);@(negedge clk);pv=0;
   for(int i=0;i<2;i++)begin
     addr=i;lv=1;data=qctl_pack_record(0,QCTL_OPCODE_WAIT_EVENT,99+i);
     do @(posedge clk);while(!lr);@(negedge clk);lv=0;
   end
   cfg=0;wait(prime);
 endtask
 initial begin
   logic [63:0] held;
   repeat(3)@(negedge clk);rst=1;load_pair();send(99);
   if(ready||idle)$fatal(1,"overbooked compatibility route");
   source=6;send(90);source=7;#1;if(ready||fault)$fatal(1,"stale generation occupied a slot");
   @(negedge clk);run=1;wait(rv);@(negedge clk);
   if(returned!=99||rg!=7||idle||d.queue_cycle_o[31:0]!=0)$fatal(1,"bad first receipt or skipped same-cycle record");
   held=stamp;
   repeat(3)begin @(posedge clk);if(!rv||returned!=99||stamp!=held||ready)$fatal(1,"stalled receipt changed");end
   @(negedge clk);ack=1;@(negedge clk);ack=0;send(100);
   wait(rv);@(negedge clk);
   if(returned!=100||stamp<=held||d.queue_cycle_o[31:0]!=1)$fatal(1,"receipt order or CE");
   ack=1;@(negedge clk);ack=0;if(!idle||rv)$fatal(1,"unretired receipt");
   source=8;send(22);if(!fault||(|d.fire))$fatal(1,"future generation");
   clear=1;run=0;@(negedge clk);clear=0;generation=8;source=8;load_pair();send(99);run=1;
   wait(rv);if(fault||rg!=8)$fatal(1,"fresh generation after clear");
   $display("PASS held receipt, stale at full, retry, same-cycle records, future fault and new epoch");$finish;
 end
 initial begin #4000;$fatal(1,"timeout");end
endmodule
