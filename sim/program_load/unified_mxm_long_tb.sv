// Product DEQUANT macro path: 1 control + 159 packed body words. No pre-decoded context injection.
module unified_mxm_long_tb;
 localparam N=484, WORDS=160, START=41, STEP=32;
 logic clk=0,rst=0,v=0,prime=0,run=0,last=0;always #5 clk=~clk;
 logic [16:0] a;logic [127:0] d; wire [48:0] payload;logic [31:0] cy=0;wire fire,ready,idle,err;
 logic [159*128-1:0] body;int launched=0,reqs=0,pos,physical=0;
 lpu_mxm_local_imem_frontend #(.TARGET_KIND(lpu_program_load_pkg::PROGRAM_TARGET_MXM_DEQUANT),
 .IMEM_DEPTH(lpu_pkg::dma_mixed_mxm_imem_depth(32)),.ACTIVE_CONTEXTS(4)) dut(
 .clk_i(clk),.rst_ni(rst),.clear_i(1'b0),.program_reset_i(1'b0),
 .load_valid_i(v),.load_address_i(a),.load_data_i(d),.load_strb_i(4'hf),.load_last_i(last),
 .prime_valid_i(prime),.run_i(run),.schedule_cycle_i(cy),.issue_ready_i(1'b1),
 .issue_instruction_o(payload),.issue_valid_o(fire),.frontend_ready_o(ready),.frontend_idle_o(idle),.fault_o(err));
 always @(posedge clk)if(rst)begin
   physical++;
   if(err || physical>16500)$fatal(1,"fault/timeout wall=%d local=%d issued=%d macrocode=%d",physical,cy,launched,dut.frontend_fault_code);
   if(dut.imem_request_valid && dut.imem_request_ready)begin if(dut.imem_request_address!=37+reqs)$fatal(1,"imem address %d ordinal %d",dut.imem_request_address,reqs);reqs++;end
   if(fire)begin if(!run || cy!=START+launched*STEP || payload!==0)$fatal(1,"issue %d logical %d",launched,cy);
      if(launched==0 || launched==N-1)$display("MXM edge=%0d ordinal=%0d logical=%0d",physical,launched,cy);launched++;end
   if(run)cy<=cy+1;
 end
 initial begin
 // 3 dict bits + 33 initial + (1+16) run + (1+1+2+2) compact template.
 body='0;body[3+:32]=START;body[36]=1;body[37+:16]=N-1;pos=59;
 for(int i=1;i<N;i++)begin body[pos+:5]=31;body[pos+6+:22]=STEP;pos+=42;end
 if((pos+127)/128!=159)$fatal(1,"fixture not a genuine 159-word body");
 repeat(4)@(negedge clk);rst=1;
 for(int i=0;i<WORDS;i++)begin a=37+i;d=(i==0)?128'((N<<4)|5):body[(i-1)*128+:128];v=1;last=i==WORDS-1;@(negedge clk);end
 v=0;prime=1;@(negedge clk);prime=0;wait(ready);@(negedge clk);
 if(dut.decoder_done || reqs>=WORDS)$fatal(1,"prefetched/decode-all START not allowed in this test");
 $display("MXM prefix edge=%0d requested=%0d of 160",physical,reqs);run=1;
 while(cy!=START+STEP*5)@(negedge clk);run=0;repeat(19)@(negedge clk);run=1;
 wait(launched==N && idle);@(negedge clk);
 if(reqs!=160)$fatal(1,"fetch total %d",reqs);
 $display("PASS MXM product macro prefix: 160 real words, 484 timed issues, 19-wall-cycle hold at due edge");$finish;
 end
endmodule
