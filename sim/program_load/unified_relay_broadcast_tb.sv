`timescale 1ns/1ps
module unified_relay_broadcast_tb;
 bit clk,rst,valid;always #5 clk=!clk;logic [7:0] q;logic [16:0] a;logic [127:0] d;logic ctrl,l;wire ready,die;
 logic [1:0] v,r,c,last;wire [127:0] data[2];wire[3:0] strb[2],kind[2];wire [7:0] idx[2];wire [16:0] addr[2];
 // One descriptor per hemisphere; independent handshakes reproduce broadcast
 // semantics without introducing a broadcast address into the SRAM interface.
 bit [1:0] sent;wire [1:0] accepted;
 assign ready=&(sent|accepted);
 always_ff @(posedge clk)if(!rst||ready)sent<=0;else sent<=sent|accepted;
 for(genvar h=0;h<2;h++)begin
   assign v[h]=valid&&!sent[h];assign accepted[h]=v[h]&&r[h];assign c[h]=ctrl;
   assign last[h]=l;assign data[h]=d;assign strb[h]=7;assign idx[h]=q;assign addr[h]=a;
 end
 assign die=0;
 int edges=0,stalls=0;int n[2];wire [1:0] idle,failed;
 for(genvar h=0;h<2;h++)begin:g
 wire [103:0] banks;wire[103:0] allow={104{h==0 || edges>=60}};wire[6:0] controls,finals;wire[27:0] strobes;wire[118:0] addresses;wire[895:0] payload;
 lpu_program_distribute_relay_chain #(.HEMISPHERE_ID(h)) relay(.clk_i(clk),.rst_ni(rst),
 .distributor_record_valid_i(v[h]),.distributor_record_ready_o(r[h]),.distributor_record_control_i(c[h]),
 .distributor_record_data_i(data[h]),.distributor_record_strb_i(strb[h]),.distributor_record_scope_i(2'(h)),
 .distributor_record_destination_i({1'(h),4'd0,idx[h]}),.distributor_record_imem_address_i(addr[h]),.distributor_record_last_i(last[h]),
 .outer_endpoint_ready_i(1'b1),.mem_endpoint_valid_o(banks),.mem_endpoint_ready_i(allow),.mem_endpoint_control_o(controls),
 .mem_endpoint_last_o(finals),.mem_endpoint_strb_o(strobes),.mem_endpoint_imem_address_o(addresses),
 .mem_endpoint_data_o(payload),.idle_o(idle[h]),.fault_o(failed[h]));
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
