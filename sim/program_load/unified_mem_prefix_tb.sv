`timescale 1ns/1ps
module unified_mem_prefix_tb;
  logic clk=0,rst=0,load=0,last=0,prime=0,run=0;
  always #5 clk=~clk;
  logic [16:0] addr;logic [127:0] data;logic [31:0] cy=0,ins,due;
  logic lr,pr,iv,pw,ready,idle,fault;logic [5:0] code;
  logic [287:0] bits;logic [383:0] img;int seen=0,writes=0,edges=0;
  lpu_mem_local_imem_frontend #(.IMEM_DEPTH(256),.ACTIVE_CONTEXTS(4)) dut(
   .clk_i(clk),.rst_ni(rst),.program_reset_i(1'b0),.clear_i(1'b0),
   .load_valid_i(load),.load_ready_o(lr),.load_imem_address_i(addr),.load_data_i(data),.load_strb_i(4'b0111),
   .load_last_i(last),.prime_valid_i(prime),.prime_ready_o(pr),.run_i(run),.schedule_cycle_i(cy),
   .mem_issue_valid_o(iv),.mem_issue_ready_i(1'b1),.mem_issue_instruction_o(ins),.mem_issue_cycle_o(due),
   .physical_write_o(pw),.configured_o(),.frontend_ready_o(ready),.frontend_idle_o(idle),.fault_o(fault),.fault_code_o(code));
  always @(posedge clk)if(rst)begin
    edges++;if(edges>3000 || fault)$fatal(1,"prefix edge=%d cycle=%d issued=%d fault=%d",edges,cy,seen,code);
    if(pw)writes++;
    if(iv)begin
      if(!run || due!==cy || cy!=1+12*seen || ins!==32'h18000)$fatal(1,"issue %d due=%d actual=%d ins=%h",seen,due,cy,ins);
      $display("MEM_ISSUE phys=%0d logical=%0d row=3 index=%0d",edges,cy,seen);seen++;
    end
    if(run)cy<=cy+1;
  end
  initial begin
    bits=0;bits[0+:3]=1;bits[3+:22]=12;bits[39+:32]=1;bits[71+:13]=3;
    bits[84]=1;bits[85+:16]=99;img={bits,96'h647};
    repeat(3)@(negedge clk);rst=1;
    for(int i=0;i<4;i++)begin addr=17'd37+i;data={32'd0,img[96*i+:96]};last=i==3;load=1;
      do @(posedge clk);while(!lr);@(negedge clk);end
    load=0;prime=1;do @(posedge clk);while(!pr);@(negedge clk);prime=0;
    while(!ready)@(negedge clk);
    if(dut.decoder_done || writes!=4)$fatal(1,"expected safe prefix before full decode");
    $display("MEM_PREFIX phys=%0d decoded_all=0 writes=%0d",edges,writes);run=1;
    while(!idle || seen!=100)@(negedge clk);
    $display("PASS MEM prefix: 100 actual issues, first logical 1, last 1189, nonzero physical iMEM base 37");$finish;
  end
endmodule
