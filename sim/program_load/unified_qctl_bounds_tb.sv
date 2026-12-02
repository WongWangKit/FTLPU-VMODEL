`timescale 1ns/1ps
module unified_qctl_bounds_tb;
 import lpu_qctl_pkg::*;logic clk=0,rst=0,cfg=0,pv=0,lv=0,ev=0,run=0;
 always #5 clk=~clk;
 logic [7:0] qi;logic [8:0] addr;logic [4:0] len;logic [63:0] eg;
 logic [227:0] mask,active,waits,ce;logic [95:0] rec;wire pr,lr,er,ready,fault,receipt;wire [7:0] code;
 int wall=0;always @(posedge clk)begin wall++;if(wall>6000)$fatal(1,"timeout");end
 lpu_qctl_global_subsystem dut(.clk_i(clk),.rst_ni(rst),.clear_i(1'b0),.run_i(run),.load_mode_i(cfg),
 .partition_valid_i(pv),.partition_ready_o(pr),.partition_queue_i(qi),.partition_base_i(addr),.partition_count_i(len),.partition_generation_i(64'd7),
 .load_valid_i(lv),.load_ready_o(lr),.load_address_i(addr),.load_data_i(rec),
 .event_valid_i(ev),.event_ready_o(er),.event_tag_i(32'd11),.event_mask_i(mask),.event_generation_i(eg),.event_phase_i(1'b0),
 .receipt_valid_o(receipt),.receipt_ready_i(1'b1),.sync_valid_i('0),.notify_ready_i('1),.mem_packet_retired_i('0),
 .queue_active_o(active),.wait_event_blocked_o(waits),.scheduler_enable_o(ce),.all_primed_o(ready),.fault_o(fault),.fault_code_o(code));
 task reset_case;@(negedge clk);run=0;ev=0;cfg=0;lv=0;pv=0;rst=0;repeat(2)@(negedge clk);rst=1;cfg=1;endtask
 task part(input integer q,base,count);qi=q;addr=base;len=count;pv=1;do @(posedge clk);while(!pr);@(negedge clk);pv=0;endtask
 task evt(input integer g);eg=g;ev=1;do @(posedge clk);while(!er);@(negedge clk);ev=0;endtask
 initial begin
  for(int c=0;c<7;c++)begin
   reset_case();
   if(c<4)begin
    part(219,0,1);lv=1;rec=qctl_pack_record(0,QCTL_OPCODE_WAIT_EVENT,11);do @(posedge clk);while(!lr);@(negedge clk);lv=0;cfg=0;
    wait(ready && active[219]);if(|active[227:220])$fatal(1,"legacy partition configured an extension queue");
    mask=228'(220'(1)<<219);
    if(c==1)mask=0;if(c==2)mask[220]=1;
    evt(c==3?8:7);
    if(c==0)begin
     run=1;do @(negedge clk);while(!waits[219] && !dut.done_o[219]);
     repeat(3)@(negedge clk);
     if(fault || !dut.done_o[219] || receipt)$fatal(1,"legacy non-phase event did not retire independently");
    end else if(!fault || code!=8'h20)$fatal(1,"bad event accepted case=%0d code=%h",c,code);
   end else if(c==4)begin part(0,0,17);if(!fault || code!=8'h11)$fatal(1,"17 records accepted");end
   else if(c==5)begin part(228,0,1);if(!fault || code!=8'h11)$fatal(1,"invalid partition accepted");end
   else begin for(int q=0;q<32;q++)part(q,q*16,16);if(fault)$fatal(1,"reject 512 records");
    part(32,0,1);if(!fault)$fatal(1,"admitted record 513");end
   $display("QCTL_BOUNDS case=%0d fault=%b code=%h",c,fault,code);
  end
  // Last advertised record is late. Wait for the far endpoint to see its
  // partition first, so the initial empty-system primed level cannot mask it.
  reset_case();part(227,0,2);addr=0;lv=1;rec=qctl_pack_record(0,QCTL_OPCODE_WAIT_EVENT,11);
  do @(posedge clk);while(!lr);@(negedge clk);lv=0;
  wait(active[227]);cfg=0;
  repeat(25)begin @(posedge clk);if(ready || fault || dut.done_o[227])$fatal(1,"incomplete region published");end
  @(negedge clk);cfg=1;addr=1;lv=1;rec=qctl_pack_record(8,QCTL_OPCODE_WAIT_EVENT,11);
  do @(posedge clk);while(!lr);@(negedge clk);lv=0;cfg=0;
  wait(ready);mask='0;mask[227]=1;run=1;
  repeat(2)begin wait(waits[227]);evt(7);wait(!waits[227]);end
  wait(dut.done_o[227]);if(fault)$fatal(1,"late refill fault");
  $display("PASS QCTL q219 legacy, mask/epoch/16/512 bounds, q227 withheld record blocks PRIME then both records retire");$finish;
 end
endmodule
