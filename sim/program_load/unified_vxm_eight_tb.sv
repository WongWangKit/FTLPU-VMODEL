// 8 private program images, not injected native config. All ALUs bypass;
 // the head uses an immediate and the remaining stages use Previous.
module unified_vxm_eight_tb;
 logic clk=0,rst=0,run=0,v=0,ctl=0,last=0;always #5 clk=~clk;
 logic [16:0] a;logic [12:0] dest;logic [127:0] d;wire r,primed,err;
 int wall=0,cy=0,dispatches=0,commands=0,executes=0;
 bit output_to_sr; int emit_count[8][2]; // [physical boundary][mirrored chain]
 initial output_to_sr=$test$plusargs("TAIL_TO_SR");
 localparam integer DEPTH=1536; // mixed32 lpu_top.PROGRAM_VXM_IMEM_DEPTH
 wire [7:0] saw_both;
 for(genvar g=0;g<8;g++)begin
  int reads=0;
  always @(posedge clk)if(rst && dut.gen_queue[g].u_frontend.req_valid && dut.gen_queue[g].u_frontend.req_ready)begin
   if(reads>=2 || dut.gen_queue[g].u_frontend.req_address!==11'(DEPTH-2+reads))$fatal(1,"queue %d address/alias ordinal %d",g,reads);
   reads++;
  end
  assign saw_both[g]=(reads==2);
 end
 for(genvar t=0;t<4;t++)begin : trace_tail
  `define V2T dut.u_execution.gen_tile[t].u_tile
  always @(posedge clk)if(run && !output_to_sr && (|`V2T.stage_result_all))
   for(int k=7;k<16;k+=8)if(`V2T.stage_result_all[k] && `V2T.stage_emit[k])
    $display("TAIL local=%0d tile=%0d stage=%0d dstSR=%b old_feedback=%h consumed=%b",cy,t,k,
     `V2T.inflight_repeat_q[k*lpu_pkg::VXM_REPEAT_CONTROL_WIDTH+lpu_pkg::VXM_REPEAT_OUTPUT_ENABLE_BIT],
     `V2T.feedback_valid_q[k*8+:8],`V2T.feedback_slot_consumed(k,`V2T.active_config.chain_length));
  `undef V2T
 end
 lpu_vxm_subsystem #(.TILES(4),.IMEM_DEPTH(DEPTH)) dut(.clk_i(clk),.rst_ni(rst),.program_reset_i(1'b0),.run_i(run),.schedule_cycle_i(cy),
 .compat_issue_i(1'b0),.compat_op_i('0),.compat_word_i('0),.program_valid_i(v),.program_ready_o(r),.program_control_i(ctl),
 .program_destination_i(dest),.program_address_i(a),.program_data_i(d),.program_strb_i(4'b0111),.program_last_i(last),
 .frontend_ready_o(primed),.west_from_mem_valid_i('0),.west_from_mem_data_i('0),.external_east_valid_i('0),.external_east_data_i('0),.fault_o(err));
 task automatic send(input int q,n,input bit prime);
 logic[53:0] c;
 c='0;c[6:4]=q==0?6:0;c[9:7]=q==0?6:1;c[12:11]=1;c[18:17]=2;c[50:19]=3;
 c[13]=(q==7 && output_to_sr);
 dest={1'b0,4'd4,8'(q)};ctl=prime;a=DEPTH-2+n;d=n==0?((12<<2)|1):{40'd0,32'h3f800000,c,2'b00};last=n==1;v=1;
 do @(posedge clk);while(!r);@(negedge clk);v=0;endtask
 always @(posedge clk)if(rst)begin
  wall++;if(wall>330 || err)$fatal(1,"VXM wall=%0d local=%0d queues=%h bundle=%b core=%b",wall,cy,dut.queue_fault,dut.bundle_fault_q,dut.execution_fault);
  if(run)begin
   cy<=cy+1;
   for(int h=0;h<8;h++)for(int b=0;b<16;b++)if(dut.east_to_mem_valid_o[h*32+b])begin
    if(!output_to_sr || h<4 || !(b inside {6,7,14,15}))$fatal(1,"unexpected result route cell=%d stream=%d",h,b);
    if(dut.east_to_mem_data_o[(h*32+b)*64+:64]!==((b%2)?{8{8'h3c}}:64'b0))$fatal(1,"non-unit FP16 result cell=%d byte=%d",h,b);
    if(b%2)begin
     if(!dut.east_to_mem_valid_o[h*32+b-1])$fatal(1,"split FP16 write");
     emit_count[h][b/8]++;
    end
   end
   if(|dut.dispatch_valid)begin if(cy!=12 || dut.dispatch_valid!==8'hff || dut.dispatch_ready!==8'hff)$fatal(1,"split dispatch");dispatches++;end
   if(dut.command_fire)begin if(dut.bundle_count!==3 || dut.configured!==8'hff)$fatal(1,"repeat/active mismatch");commands++;end
   if(dut.execute_valid && dut.execute_ready)begin executes++;$display("VXM repeat logical=%0d ordinal=%0d",cy,executes);end
   if(cy==100)begin if(saw_both!==8'hff || dispatches!=1 || commands!=1 || executes!=3 || !dut.done_o && !dut.completed_q)$fatal(1,"did not retire bundle %0d/%0d/%0d",dispatches,commands,executes);
    if(output_to_sr)for(int h=4;h<8;h++)for(int j=0;j<2;j++)if(emit_count[h][j]!=3)$fatal(1,"missing SR repeat cell=%d chain=%d count=%d",h,j,emit_count[h][j]);
    $display("PASS all eight Raw96 queues fetch 1534/1535, same-cycle issue, three executions; SR sink=%b",output_to_sr);$finish;end
  end
 end
 initial begin repeat(4)@(negedge clk);rst=1;for(int q=0;q<8;q++)begin send(q,0,0);send(q,1,0);end
 for(int q=0;q<8;q++)send(q,0,1);wait(primed);@(negedge clk);run=1;end
endmodule
