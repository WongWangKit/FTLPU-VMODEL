// Twelve independent extended templates. No run can reuse the next run's operand.
`timescale 1ns/1ps
module sxm_macro_long_tb;
 bit clk,rst_n,clear,wr,prime,run,last;always #5 clk=!clk;
 logic [16:0] addr;logic [95:0] data;logic [31:0] cycle;logic [3:0] strb=7;
 wire issue,ready,idle,fault;wire [15:0] op;
 lpu_sxm_local_imem_frontend #(.T(4),.DEPTH(32)) dut(.clk,.rst_n,.program_reset_i(clear),
   .wr,.prime,.run,.last,.addr,.data,.strb,.cycle,.issue,.ready,.idle,.op,.fault);
 bit [3071:0] bits;int pos=0,words=0,issued=0;
 task automatic put(input int n,input logic [63:0] value);
   for(int i=0;i<n;i++)bits[pos+i]=value[i];pos+=n;
 endtask
 function automatic int operand(input int i);return ((8+i)<<6)|(i%8);endfunction
 task automatic word_at(input int a,input logic [95:0] d,input bit stop);
   wr=1;addr=a;data=d;last=stop;@(negedge clk);wr=0;
 endtask
 task automatic reload;
   clear=1;wr=0;prime=0;run=0;@(negedge clk);clear=0;#1;
   if(fault!==0 || ready!==1 || idle!==1)$fatal(1,"bad program reset");
 endtask
 initial begin
   repeat(3)@(negedge clk);rst_n=1;
   // Enforce load strb, contiguous writes, physical extent, and post-LAST ownership.
   strb=15;word_at(0,0,1);if(fault!==1)$fatal(1,"bad strb");reload();strb=7;
   word_at(4,0,0);word_at(6,0,1);if(fault!==1)$fatal(1,"hole");reload();
   word_at(32,0,1);if(fault!==1)$fatal(1,"out of range");reload();
   word_at(31,0,1);word_at(0,0,1);if(fault!==1)$fatal(1,"write after seal");reload();
   put(32,'hc7);put(64,0);put(3,1);put(36,8);put(32,12);
   for(int i=0;i<12;i++)begin
     put(1,0);put(1,1);put(15,operand(i));put(32,1);put(32,1);
     put(32,0);put(32,1);put(32,1);put(32,0);put(2,0);
     if(i!=0)put(1,0);
   end
   words=(pos+95)/96;
   for(int i=0;i<words;i++)word_at(1+i,bits[i*96+:96],i==words-1);
   prime=1;@(negedge clk);prime=0;wait(ready || fault);@(negedge clk);
   if(fault!==0 || dut.u_fetch.returns==0 || dut.u_macro.decoder_done_o!==0)
     $fatal(1,"long PRIME did not overlap fetch");
   for(int c=0;c<=104;c++)begin
     bit fire;fire=c>=12 && c<=100 && (c-12)%8==0;
     if(c==44)begin run=0;cycle=c;repeat(6)begin #1;
       if(issue!==0 || fault!==0)$fatal(1,"pause emitted issue");@(negedge clk);end end
     run=1;cycle=c;#1;
     if(fault!==0 || issue!==fire || (issue && op!==16'(16'h8000|operand(issued))))
       $fatal(1,"long C%0d ordinal %0d want=%b got=%b op=%h expected=%h fault=%b ff=%b sf=%b df=%b state=%d remaining=%d used=%d fetch=%d last=%b due=%d",c,issued,fire,issue,op,16'(16'h8000|operand(issued)),fault,dut.ff,dut.u_macro.sf,dut.u_macro.df,dut.u_macro.u_decoder.st,dut.u_macro.u_decoder.remaining,dut.u_macro.u_decoder.used,dut.u_fetch.returns,dut.u_macro.u_decoder.last_q,dut.u_macro.u_scheduler.due);
     if(issue)issued++;@(negedge clk);
   end
   if(issued!=12 || idle!==1 || dut.u_macro.decoder_done_o!==1)$fatal(1,"drain");
   $display("PASS SXM %0d words, 12 extended templates, fetch still active at START, six paused edges and four load rejects",words);$finish;
 end
 initial begin #15000;$fatal(1,"timeout");end
endmodule
