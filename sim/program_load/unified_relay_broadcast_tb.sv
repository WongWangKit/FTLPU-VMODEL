`timescale 1ns/1ps
module unified_relay_broadcast_tb;
 bit clk,rst,valid;always #5 clk=!clk;logic [7:0] q;logic [16:0] a;logic [127:0] d;logic ctrl,l;wire ready,die;
 logic [1:0] v,r,c,last;wire [127:0] data[2];wire[3:0] strb[2],kind[2];wire [7:0] idx[2];wire [16:0] addr[2];
 lpu_program_load_distributor fan(.clk_i(clk),.rst_ni(rst),.input_valid_i(valid),.input_ready_o(ready),.input_control_i(ctrl),.input_data_i(d),.input_strb_i(4'b0111),.input_hemisphere_i(2'd2),.input_target_kind_i(4'b0),.input_queue_id_i(q),.input_imem_address_i(a),.input_last_i(l),.fault_o(die),
 .east_valid_o(v[0]),.east_ready_i(r[0]),.east_control_o(c[0]),.east_data_o(data[0]),.east_strb_o(strb[0]),.east_target_kind_o(kind[0]),.east_queue_id_o(idx[0]),.east_imem_address_o(addr[0]),.east_last_o(last[0]),
 .west_valid_o(v[1]),.west_ready_i(r[1]),.west_control_o(c[1]),.west_data_o(data[1]),.west_strb_o(strb[1]),.west_target_kind_o(kind[1]),.west_queue_id_o(idx[1]),.west_imem_address_o(addr[1]),.west_last_o(last[1]));
 int edges=0,stalls=0;int n[2];wire [1:0] idle,failed;
 for(genvar h=0;h<2;h++)begin:g
 wire [103:0] banks;wire[103:0] allow={104{h==0 || edges>=60}};wire[6:0] controls,finals;wire[27:0] strobes;wire[118:0] addresses;wire[895:0] payload;
 lpu_product_program_relay #(.H(h)) relay(.clk_i(clk),.rst_ni(rst),.in_valid(v[h]),.in_ready(r[h]),.in_ctl(c[h]),.in_last(last[h]),.in_kind(kind[h]),.in_strb(strb[h]),.in_idx(idx[h]),.in_addr(addr[h]),.in_data(data[h]),.fu_ready(1'b1),.bank_valid(banks),.bank_ready(allow),.bank_ctl(controls),.bank_last(finals),.bank_strb(strobes),.bank_addr(addresses),.bank_data(payload),.idle(idle[h]),.fault(failed[h]));
 always @(posedge clk)if(rst && |(banks & allow))begin
 int ex,regno;ex=(n[h]<2)?0:103;regno=ex/16;
 if(banks!==(104'd1<<ex) || controls[regno] !== (n[h]==17) || addresses[regno*17+:17]!==17'(21+n[h]) ||
    payload[regno*128+:128]!==128'('h800+n[h]) || strobes[regno*4+:4]!==7 || finals[regno] !== (n[h]==16))$fatal(1,"half %0d bank/metadata n=%0d mask=%h",h,n[h],banks);
 $display("RELAY edge=%0d half=%0d bank=%0d address=%0d control=%b",edges,h,ex,addresses[regno*17+:17],controls[regno]);n[h]++;
 end end
 always @(posedge clk)if(rst)begin edges++;if(valid && !ready)stalls++;if(edges>360 || die || |failed)$fatal(1,"relay did not retire cleanly");end
 initial begin n[0]=0;n[1]=0;repeat(3)@(negedge clk);rst=1;
 for(int i=0;i<18;i++)begin @(negedge clk);valid=1;q=i<2?0:103;a=21+i;d='h800+i;ctrl=i==17;l=i==16;do @(posedge clk);while(!ready);end
 @(negedge clk);valid=0;wait(n[0]==18 && n[1]==18);repeat(5)@(negedge clk);
 if(n[0]!=18 || n[1]!=18 || !( &idle) || !stalls)$fatal(1,"duplicates/stall coverage");
 $display("PASS relay broadcast: both halves 18 ordered transfers bank0/103, producer stalls=%0d",stalls);$finish;end
endmodule
