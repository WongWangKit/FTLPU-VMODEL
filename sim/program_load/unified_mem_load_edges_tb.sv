module unified_mem_load_edges_tb;
 logic clk=0,rst=0,v=0,prime=0,pw,lr,pr,err,ready,issued,idle,configured;
 logic [16:0] addr;logic [3:0] st;logic [127:0] wordv;logic [5:0] code;
 int commits,issues;
 always #5 clk=~clk;
 lpu_mem_local_imem_frontend #(.IMEM_DEPTH(257),.ACTIVE_CONTEXTS(4)) dut(
 .clk_i(clk),.rst_ni(rst),.program_reset_i(1'b0),.clear_i(1'b0),.load_valid_i(v),.load_ready_o(lr),
 .load_imem_address_i(addr),.load_data_i(wordv),.load_strb_i(st),.load_last_i(1'b1),
 .prime_valid_i(prime),.prime_ready_o(pr),.run_i(1'b0),.schedule_cycle_i(32'd0),
 .mem_issue_valid_o(issued),.mem_issue_ready_i(1'b1),.physical_write_o(pw),
 .configured_o(configured),.frontend_ready_o(ready),.frontend_idle_o(idle),.fault_o(err),.fault_code_o(code));
 always @(posedge clk) if(rst)begin if(pw)commits++;if(issued)issues++;end
 task automatic reset_image;rst=0;v=0;prime=0;repeat(3)@(negedge clk);commits=0;issues=0;rst=1;@(negedge clk);endtask
 task automatic send(int a,logic [3:0] s,logic [127:0] w);
   addr=a;st=s;wordv=w;v=1;do @(posedge clk);while(!lr);@(negedge clk);v=0;
 endtask
 initial begin
 for(int t=0;t<6;t++)begin
   reset_image();
   // 256 is the last physical address, 257 fits the bus but not the array.
   send(t==2?257:256,t==1?4'b1011:4'b0111,
        t==3?(128'd1<<95)|128'h15:t==4?128'h1:128'h15);
   if(t==1 || t==2)begin
     if(!err || code!=1 || commits!=0 || configured)$fatal(1,"invalid write accepted t=%0d",t);
   end else begin
     if(commits!=1 || err || !configured)$fatal(1,"last legal slot not written");
     prime=1;do @(posedge clk);while(!pr);@(negedge clk);prime=0;
     if(t==3 || t==4)begin wait(err);if(code!=5 || ready || issues)$fatal(1,"malformed control escaped t=%0d",t);end
     else begin wait(ready);repeat(8)@(negedge clk);if(err || issues || !idle)$fatal(1,"disabled segment");end
   end
 end
 $display("PASS MEM leaf: last physical slot, first illegal address, bad strobe, reserved/control faults, reset then disabled image");$finish;
 end
 initial begin repeat(400)@(posedge clk);$fatal(1,"timeout");end
endmodule
