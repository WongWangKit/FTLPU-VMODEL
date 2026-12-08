`timescale 1ns/1ps
module unified_vxm_fp16_tb;
 bit clk,rst,run,v,ctrl,last;always #5 clk=!clk;
 logic [31:0] cy=0;logic [12:0] dst;logic [16:0] addr;logic[127:0] data;wire ready,primed,fault;
 logic [63:0] sv;logic [4095:0] sd;wire[63:0] ov;wire[4095:0] od;
 logic[255:0] image[2];logic[15:0] inp[64],expected[64];int fired=0,outputs=0,ticks=0;
 lpu_vxm_subsystem #(.TILES(1),.IMEM_DEPTH(16)) dut(.clk_i(clk),.rst_ni(rst),.program_reset_i(1'b0),.run_i(run),.schedule_cycle_i(cy),
 .lut_config_valid_i('0),.lut_config_bank_i('0),.lut_config_input_min_i('0),.lut_config_segment_width_i('0),.lut_write_valid_i('0),.lut_write_bank_i('0),.lut_write_address_i('0),.lut_write_k_i('0),.lut_write_b_i('0),.lut_write_log_i('0),.program_valid_i(v),.program_ready_o(ready),.program_control_i(ctrl),
 .program_destination_i(dst),.program_address_i(addr),.program_data_i(data),.program_strb_i(4'b0111),.program_last_i(last),
 .frontend_ready_o(primed),.west_from_mem_valid_i(sv),.west_from_mem_data_i(sd),.external_east_valid_i('0),.external_east_data_i('0),
 .east_to_mem_valid_o(ov),.east_to_mem_data_o(od),.fault_o(fault));
 task automatic record(input int q,a,input bit prime);@(negedge clk);v=1;ctrl=prime;dst={1'b0,4'd4,8'(q)};addr=a;data=128'(image[q][a*96+:96]);last=a==1;do @(posedge clk);while(!ready);@(negedge clk);v=0;endtask
 always_comb begin sv=0;sd=0;if(run && cy==17)begin sv[31:0]=32'hf000f;
 for(int h=0;h<2;h++)for(int p=0;p<4;p++)for(int b=0;b<8;b++)sd[(16*h+p)*64+8*b+:8]=inp[h*8+b][(p%2)*8+:8];end end
 always @(posedge clk)if(rst)begin
  if(++ticks>280 || fault)$fatal(1,"timeout/fault C%0d issues=%0d outputs=%0d",cy,fired,outputs);
  if(run)begin
   cy<=cy+1;
   if(dut.dispatch_valid!=0)$display("VXM D C%0d records=%h/%h",cy,dut.dispatch_config[0],dut.dispatch_config[1]);
   if(dut.gen_queue[1].u_frontend.decode_fire)$display("VXM decoded raw=%h config=%h",dut.gen_queue[1].u_frontend.word_data,dut.gen_queue[1].u_frontend.decoded);
   if(dut.command_fire)begin
    $display("VXM C C%0d local=%h global=%h phase=%h count=%0d",cy,dut.bundle_local,dut.bundle_global,dut.bundle_phase,dut.bundle_count);
    if({dut.bundle_local,dut.bundle_global,dut.bundle_phase,dut.bundle_count}!=={56'h4,15'd0,4'b1001,32'd1})$fatal(1,"bad retained VXM decode");
    fired++;
   end
   if(|dut.u_execution.produced_valid)begin
    if(dut.u_execution.produced_valid!==64'h0000030300000000)$fatal(1,"result mask %h",dut.u_execution.produced_valid);
    for(int h=0;h<2;h++)for(int b=0;b<8;b++)if({od[(32+8*h+1)*64+8*b+:8],od[(32+8*h)*64+8*b+:8]}!==expected[h*8+b])$fatal(1,"value %0d",h*8+b);
    $display("VXM result C%0d",cy);outputs++;
   end
   if(cy==42)begin if(fired!=1||outputs!=1)$fatal(1,"missing numerical output");$display("PASS VXM retained raw decode and 16 FP16 golden results");$finish;end
  end
 end
 initial begin $readmemh("queues.hex",image);$readmemh("input.hex",inp);$readmemh("fp_golden.hex",expected);
 repeat(3)@(negedge clk);rst=1;
 for(int q=0;q<2;q++)begin record(q,0,0);record(q,1,0);end
 for(int q=0;q<2;q++)record(q,0,1);
 wait(primed);@(negedge clk);run=1;end
endmodule
