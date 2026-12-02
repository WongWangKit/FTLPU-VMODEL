`timescale 1ns/1ps
module unified_sram_r1_tb;
 bit clk,rst,ce,we; logic [12:0] addr; logic [127:0] wr;
 wire valid;wire [127:0] rd;
 localparam logic [127:0] A=128'h123456789abc_def0_89ab_cdef_01234567;
 localparam logic [127:0] B=~A;
 always #5 clk=!clk;
 lpu_sram #(.DEPTH(8192),.DATA_WIDTH(128)) dut(.clk_i(clk),.rst_ni(rst),.cen_i(ce),
 .wen_i(we),.address_i(addr),.wdata_i(wr),.rvalid_o(valid),.rdata_o(rd));
 task automatic step(input bit en,w,input logic [12:0] a,input logic [127:0] d,expected,input bit rv);
  ce=en;we=w;addr=a;wr=d;@(posedge clk);#1;
  if({valid,rd}!=={rv,expected})$fatal(1,"R1 en=%b we=%b addr=%h got valid=%b data=%h",en,w,a,valid,rd);
  @(negedge clk);
 endtask
 initial begin
  @(negedge clk);rst=1;
  step(1,1,0,A,0,0);step(1,1,8191,B,0,0);
  step(1,0,8191,0,B,1);step(0,0,0,0,B,0);step(1,0,0,0,A,1);
  #1;rst=0;#1;if({valid,rd}!==129'd0)$fatal(1,"reset must invalidate data before next clock");
  step(1,1,0,~A,0,0);rst=1;
  step(1,0,0,0,A,1);step(1,1,8191,A,A,0);step(1,0,8191,0,A,1);
  $display("PASS SRAM 8192x128 RegisteredR1: first/last row, hold, asynchronous output reset, ignored reset write and retained contents");$finish;
 end
endmodule
