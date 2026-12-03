`timescale 1ns/1ps
module mem_diag_reject_tb;
 localparam T=4;
 bit clk,rst_n,v;logic [31:0] cmd;logic [63:0] stamp;always #5 clk=!clk;
 wire [1:0] err;wire [2*T-1:0] commits,rv;
 wire [2*T*64-1:0] data;wire [2*64*T-1:0] consume;
 mem_slice #(.P_TILE_ROWS(T),.P_MEM_BANK_DEPTH_ROWS(64),.P_MEM_ACTIVE_ROWS(32)) dut(
   .clk_i(clk),.rst_ni(rst_n),.bank_issue_valid_i({1'b0,v}),.bank_issue_i({32'd0,cmd}),
   .sr_state_valid_i({64*T{1'b1}}),.sr_state_data_i({64*T{stamp}}),.producer_collision_i('0),
   .sr_consume_o(consume),.sr_inject_valid_o(rv),.sr_inject_data_o(data),
   .normal_write_committed_o(commits),.mem_fault_valid_o(err));
 task automatic issue(input logic [31:0] word_,input bit reject,read_,tap);
   int reads,writes,cons;reads=0;writes=0;cons=0;
   @(negedge clk);v=1;cmd=word_;
   for(int i=0;i<T+2;i++)begin
     #1;if(err!=={1'b0,(reject && i==0)})$fatal(1,"wrong admission %h",word_);
     cons+=$countones(consume);
     @(posedge clk);#1;writes+=$countones(commits);reads+=$countones(rv);
     for(int t=0;t<T;t++)if(rv[t] && data[64*t+:64]!==64'hcafe)$fatal(1,"corrupt SRAM row");
     @(negedge clk);v=0;
   end
   if(cons!=(!reject&&!read_&&!tap?T:0) || writes!=(!reject&&!read_&&!tap?T:0) || reads!=(!reject&&read_?T:0))
     $fatal(1,"side effect mismatch cmd=%h cons=%d commits=%d reads=%d",word_,cons,writes,reads);
 endtask
 initial begin
   repeat(2)@(negedge clk);rst_n=1;stamp=64'hcafe;
   // Retained ordinary WriteTap writes without consuming/normal DMA retirement.
   issue(32'h80000001,0,0,1);
   stamp=64'hbad;
   issue(32'h80000005,1,1,0);issue(32'h80000006,1,0,0);
   issue(32'h00100006,1,0,0);issue(32'h00000206,1,0,0);
   issue(32'h00000002,1,0,0);
   issue(32'h00000000,0,1,0); // unchanged after all rejected commands
   $display("PASS MEM illegal diagonal preserve/address/map, retired opcode; ordinary WriteTap retained");$finish;
 end
endmodule
