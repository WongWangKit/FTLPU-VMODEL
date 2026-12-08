// 8 private program images, not injected native config.
// Modes (same elaborated snapshot, selected via runtime plusargs):
//   default                   : 2 bundles (1533..1535), bundle 0 writes +1.0 to tail feedback slot,
//                               bundle 1 consumes Feedback with Q0 NEG and emits -1.0 to SR.
//   +TAIL_TO_SR               : 1 bundle (1534..1535), repeat=3 bypass +1.0 directly to SR.
//   +FEEDBACK_OVERWRITE_FAULT : 1 bundle (1534..1535), repeat=3 writes tail feedback slot without
//                               head consumption; expects execution-core overwrite protection fault.
module unified_vxm_eight_tb;
 logic clk=0,rst=0,run=0,v=0,ctl=0,last=0;always #5 clk=~clk;
 logic [16:0] a;logic [12:0] dest;logic [127:0] d;wire r,primed,err;
 int wall=0,cy=0,dispatches=0,commands=0,executes=0,sr_writes=0;
 int feedback_writes=0,feedback_consumes=0;
 bit output_to_sr,overwrite_fault_test,feedback_loop,saw_overwrite_hazard;
 int word_count;
 int emit_count[8][2]; // [physical boundary][mirrored chain]
 initial begin
  output_to_sr=$test$plusargs("TAIL_TO_SR");
  overwrite_fault_test=$test$plusargs("FEEDBACK_OVERWRITE_FAULT");
  if(output_to_sr && overwrite_fault_test)$fatal(1,"mutually exclusive plusargs");
  feedback_loop=!output_to_sr && !overwrite_fault_test;
  word_count=feedback_loop ? 3 : 2;
 end
 localparam integer DEPTH=1536; // mixed32 lpu_top.PROGRAM_VXM_IMEM_DEPTH
 wire [7:0] saw_all;
 for(genvar g=0;g<8;g++)begin
  int reads=0;
  always @(posedge clk)if(rst && dut.gen_queue[g].u_frontend.req_valid && dut.gen_queue[g].u_frontend.req_ready)begin
   if(reads>=word_count || dut.gen_queue[g].u_frontend.req_address!==11'(DEPTH-word_count+reads))
    $fatal(1,"queue %d address/alias ordinal %d",g,reads);
   reads++;
  end
  assign saw_all[g]=(reads==word_count);
 end
 logic [3:0] tile_feedback_nonzero;
 for(genvar t=0;t<4;t++)begin : trace_tail
  `define V2T dut.u_execution.gen_tile[t].u_tile
  assign tile_feedback_nonzero[t]=|(`V2T.feedback_valid_q);
  always @(posedge clk)if(run && !output_to_sr)begin
   for(int k=7;k<16;k+=8)begin
    if(`V2T.feedback_slot_consumed(k,`V2T.active_config.chain_length))begin
     feedback_consumes++;
     $display("FB_CONSUME local=%0d tile=%0d stage=%0d",cy,t,k);
    end
    if(`V2T.stage_result_all[k] && `V2T.stage_emit[k])begin
     logic dst_sr,consumed;
     logic [7:0] old_fb;
     dst_sr=`V2T.inflight_repeat_q[k*lpu_pkg::VXM_REPEAT_CONTROL_WIDTH+lpu_pkg::VXM_REPEAT_OUTPUT_ENABLE_BIT];
     old_fb=`V2T.feedback_valid_q[k*8+:8];
     consumed=`V2T.feedback_slot_consumed(k,`V2T.active_config.chain_length);
     if(!dst_sr)begin
      feedback_writes++;
      if((|old_fb) && !consumed)saw_overwrite_hazard=1'b1;
     end
     $display("TAIL local=%0d tile=%0d stage=%0d dstSR=%b old_feedback=%h consumed=%b",cy,t,k,dst_sr,old_fb,consumed);
    end
   end
  end
  `undef V2T
 end
 lpu_vxm_subsystem #(.TILES(4),.IMEM_DEPTH(DEPTH)) dut(.clk_i(clk),.rst_ni(rst),.program_reset_i(1'b0),.run_i(run),.schedule_cycle_i(cy),
 .lut_config_valid_i('0),.lut_config_bank_i('0),.lut_config_input_min_i('0),.lut_config_segment_width_i('0),.lut_write_valid_i('0),.lut_write_bank_i('0),.lut_write_address_i('0),.lut_write_k_i('0),.lut_write_b_i('0),.lut_write_log_i('0),.program_valid_i(v),.program_ready_o(r),.program_control_i(ctl),
 .program_destination_i(dest),.program_address_i(a),.program_data_i(d),.program_strb_i(4'b0111),.program_last_i(last),
 .frontend_ready_o(primed),.west_from_mem_valid_i('0),.west_from_mem_data_i('0),.external_east_valid_i('0),.external_east_data_i('0),.fault_o(err));
 task automatic send(input int q,n,input bit prime);
 logic [53:0] c;
 logic [31:0] imm;
 c='0;imm=32'h3f800000; // FP32 +1.0
 if(feedback_loop && n==1)begin
  // Bundle 0: head takes immediate +1.0 (BYPASS), tail writes feedback slot.
  c[3:0]=4'd0;c[6:4]=q==0?3'd6:3'd0;c[9:7]=q==0?3'd6:3'd1;c[12:11]=2'd1;c[18:17]=2'd2;c[50:19]=32'd1;c[13]=1'b0;
 end else if(feedback_loop && n==2)begin
  // Bundle 1: head consumes feedback slot with NEG (-1.0), tail writes SR.
  c[3:0]=q==0?4'd4:4'd0;c[6:4]=q==0?3'd7:3'd0;c[9:7]=q==0?3'd6:3'd1;c[12:11]=2'd1;c[18:17]=2'd2;c[50:19]=32'd1;c[13]=(q==7);
  imm=32'h00000000;
 end else begin
  // Repeat=3 bypass +1.0; either writes SR (+TAIL_TO_SR) or overwrites feedback slot (+FEEDBACK_OVERWRITE_FAULT).
  c[3:0]=4'd0;c[6:4]=q==0?3'd6:3'd0;c[9:7]=q==0?3'd6:3'd1;c[12:11]=2'd1;c[18:17]=2'd2;c[50:19]=32'd3;c[13]=(q==7 && output_to_sr);
 end
 dest={1'b0,4'd4,8'(q)};ctl=prime;a=DEPTH-word_count+n;
 d=(n==0)?((12<<2)|1):{40'd0,imm,c,2'b00};
 last=(n==word_count-1);v=1;
 do @(posedge clk);while(!r);@(negedge clk);v=0;endtask
 always @(posedge clk)if(rst)begin
  wall++;
  if(wall>330)$fatal(1,"VXM timeout wall=%0d local=%0d queues=%h bundle=%b core=%b",wall,cy,dut.queue_fault,dut.bundle_fault_q,dut.execution_fault);
  if(err)begin
   if(overwrite_fault_test && saw_overwrite_hazard && dut.execution_fault===1'b1 &&
      dut.queue_fault===8'h00 && dut.bundle_fault_q===1'b0 && sr_writes==0)begin
    $display("PASS feedback overwrite guard: core fault at local=%0d after unread feedback_valid=ff; queues=00 bundle=0 sr_writes=0",cy);
    $finish;
   end
   $fatal(1,"VXM wall=%0d local=%0d queues=%h bundle=%b core=%b hazard=%b",wall,cy,dut.queue_fault,dut.bundle_fault_q,dut.execution_fault,saw_overwrite_hazard);
  end
  if(run)begin
   cy<=cy+1;
   for(int h=0;h<8;h++)for(int b=0;b<16;b++)if(dut.east_to_mem_valid_o[h*32+b])begin
    logic [7:0] expect_hi;
    sr_writes++;
    if(overwrite_fault_test || h<4 || !(b inside {6,7,14,15}))$fatal(1,"unexpected result route cell=%d stream=%d",h,b);
    expect_hi=feedback_loop ? 8'hbc : 8'h3c; // -1.0 for feedback NEG loop, +1.0 for TAIL_TO_SR
    if(dut.east_to_mem_data_o[(h*32+b)*64+:64]!==((b%2)?{8{expect_hi}}:64'b0))
     $fatal(1,"unexpected FP16 result cell=%d byte=%d got=%h",h,b,dut.east_to_mem_data_o[(h*32+b)*64+:64]);
    if(b%2)begin
     if(!dut.east_to_mem_valid_o[h*32+b-1])$fatal(1,"split FP16 write");
     emit_count[h][b/8]++;
    end
   end
   if(|dut.dispatch_valid)begin
    if(dut.dispatch_valid!==8'hff || dut.dispatch_ready!==8'hff)$fatal(1,"split dispatch cy=%0d",cy);
    if(feedback_loop)begin
     if((dispatches==0 && cy!=12) || (dispatches==1 && cy!=13) || dispatches>=2)$fatal(1,"unexpected dispatch cy=%0d ord=%0d",cy,dispatches);
    end else if(cy!=12 || dispatches!=0)$fatal(1,"unexpected dispatch cy=%0d ord=%0d",cy,dispatches);
    dispatches++;
   end
   if(dut.command_fire)begin
    if(dut.configured!==8'hff || dut.bundle_count!==(feedback_loop?32'd1:32'd3))$fatal(1,"repeat/active mismatch");
    commands++;
   end
   if(dut.execute_valid && dut.execute_ready)begin executes++;$display("VXM repeat logical=%0d ordinal=%0d",cy,executes);end
   if(cy==120)begin
    if(overwrite_fault_test)$fatal(1,"expected feedback overwrite fault did not trigger");
    if(feedback_loop)begin
     if(saw_all!==8'hff || dispatches!=2 || commands!=2 || executes!=2 || !(dut.done_o || dut.completed_q))
      $fatal(1,"did not retire feedback loop %0d/%0d/%0d",dispatches,commands,executes);
     if(feedback_writes!=8 || feedback_consumes!=8 || (|tile_feedback_nonzero))
      $fatal(1,"feedback slot mismatch writes=%0d consumes=%0d rem=%b",feedback_writes,feedback_consumes,tile_feedback_nonzero);
     for(int h=4;h<8;h++)for(int j=0;j<2;j++)if(emit_count[h][j]!=1)$fatal(1,"missing feedback SR cell=%d chain=%d count=%d",h,j,emit_count[h][j]);
     $display("PASS all eight Raw96 queues fetch 1533..1535, feedback loop write(+1.0)->consume(NEG)->SR(-1.0) drained cleanly");
    end else begin
     if(saw_all!==8'hff || dispatches!=1 || commands!=1 || executes!=3 || !(dut.done_o || dut.completed_q))
      $fatal(1,"did not retire bundle %0d/%0d/%0d",dispatches,commands,executes);
     for(int h=4;h<8;h++)for(int j=0;j<2;j++)if(emit_count[h][j]!=3)$fatal(1,"missing SR repeat cell=%d chain=%d count=%d",h,j,emit_count[h][j]);
     $display("PASS all eight Raw96 queues fetch 1534/1535, same-cycle issue, three executions; SR sink=1");
    end
    $finish;
   end
  end
 end
 initial begin repeat(4)@(negedge clk);rst=1;for(int q=0;q<8;q++)for(int n=0;n<word_count;n++)send(q,n,0);
 for(int q=0;q<8;q++)send(q,0,1);wait(primed);@(negedge clk);run=1;end
endmodule
