 `timescale 1ns/1ps
module lpu_transport_freeze_tb;
 bit clk_i,rst_ni;always #5 clk_i=!clk_i;
 bit native_req,peer_req,ip_busy,bus_ready,peer_hem,mem_hem,native_ret;
 wire wave_live,wave_peer,wave_half,rr_peer,held,held_peer,pick;
 wire bus_req=pick?peer_req:native_req;
 lpu_transport_wave_arbiter #(.WAVE(1)) arb(.*);
 bit dma_busy_o,result_v,peer_busy_o,dma_hem_i,peer_hem_i,boundary_ok,endpoint_execution_drained,peer_cmd_valid_i,bg,dma_desc_valid_i,last_was_bg;
 logic [6:0] dma_bank_i=2,peer_bank_i=2,mem_bank=2,peer_bank=2;
 wire dctx,host_ctx,same_input,context_turn,give_peer,data_slot,permit;
 wire dma_indexed_i=0,index_work=0;
 wire peer_cmd_ready_o=permit&&!peer_busy_o;
 wire dma_desc_ready_o=data_slot&&!give_peer&&!dctx;
 lpu_transport_context_admission #(.WAVE(1)) adm(.*);
 bit owner,half,expected_turn,pending,pending_peer,choice,fire,live;
 int grants,ties,singles,blocked,withdrawals,retired,delay,ctxgrants,random_state=11391;
 task automatic roll; random_state=random_state*1664525+1013904223;endtask
 initial begin
 repeat(2)@(negedge clk_i);rst_ni=1;peer_hem=1;
 for(int i=0;i<30000;i++)begin
   roll();native_req=grants<1100 || random_state[9];peer_req=grants<1100 || random_state[7];
   if(pending && !(pending_peer?peer_req:native_req))withdrawals++;
   choice=live?owner:(pending && (pending_peer?peer_req:native_req)?pending_peer:(peer_req&&(!native_req||expected_turn)));
   bus_ready=!live && random_state[14];native_ret=live&&delay==0;
   @(posedge clk_i);
   if({rr_peer,wave_live,pick}!=={expected_turn,live,choice} || live && {wave_peer,wave_half}!=={owner,half})$fatal(1,"selection/owner drift");
   fire=!live&&bus_req&&bus_ready;
   if(live)begin if(native_ret)begin retired++;live=0;end else delay--;end
   else if(fire)begin
     if(grants<1100 && choice!==grants[0])$fatal(1,"strict RR");
     if(native_req&&peer_req)ties++;else singles++;
     live=1;owner=choice;half=choice?peer_hem:mem_hem;expected_turn=!choice;pending=0;grants++;delay=int'(unsigned'(random_state[5:4]));
   end else begin pending=bus_req;pending_peer=choice;if(bus_req)blocked++;end
   @(negedge clk_i);if(grants>=4096&&!live)break;
 end
 if(grants<4096 || retired!=grants || withdrawals==0 || singles==0)$fatal;
 native_req=0;peer_req=0;native_ret=0;peer_hem=0;
 boundary_ok=1;endpoint_execution_drained=1;dma_desc_valid_i=1;peer_cmd_valid_i=1;
 // Same physical key. Drive actual accepted state back through the engine pins.
 for(int i=0;i<1100;i++)begin
  @(posedge clk_i);if({peer_cmd_ready_o,dma_desc_ready_o}!==(i[0]?2'b10:2'b01))$fatal(1,"same-bank RR");
  @(negedge clk_i);peer_busy_o=i[0];result_v=!i[0];
  repeat(3)begin @(posedge clk_i);if(peer_cmd_ready_o||dma_desc_ready_o)$fatal(1,"reservation before ACK");end
  @(negedge clk_i);peer_busy_o=0;result_v=0;ctxgrants++;
 end
 $display("FAIR PASS grants=%0d retires=%0d ties=%0d singles=%0d blocked=%0d withdrawn=%0d same_bank=%0d",grants,retired,ties,singles,blocked,withdrawals,ctxgrants);$finish;
 end
endmodule
