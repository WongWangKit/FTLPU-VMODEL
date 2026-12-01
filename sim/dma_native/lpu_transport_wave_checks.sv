`timescale 1ns/1ps
// Test-only, clock-edge contract for a product lpu_top with TRANSPORT_WAVE=1.
// The run matrix instantiates this monitor on the real native request mux.
module lpu_transport_wave_checks #(parameter int W=256)(
 input logic clk,rst_n,live,owner,half,rr,program_busy,host_busy,data_ctx,
 input logic req,ready,peer_sel,peer_req,data_req,peer_ready,data_ready,
 input logic ret,peer_ret,data_ret,held,held_owner,is_bg,write_dir,request_half,
 input logic [6:0] bank,input logic [14:0] row,input logic [4:0] sr,input logic [W-1:0] payload);
 wire start=!program_busy && req && ready;
 assert property(@(posedge clk) disable iff(!rst_n)
   live && !ret |=> live && $stable({owner,half})) else $fatal(1,"in-flight owner/half changed");
 assert property(@(posedge clk) disable iff(!rst_n)
   live && ret |=> !live) else $fatal(1,"retired Wave did not release ownership");
 assert property(@(posedge clk) disable iff(!rst_n)
   start |=> live && owner==$past(peer_sel) && half==$past(request_half) && rr!=owner)
     else $fatal(1,"actual handshake not captured");
 assert property(@(posedge clk) disable iff(!rst_n)
   !start |=> $stable(rr)) else $fatal(1,"RR changed without service");
 assert property(@(posedge clk) disable iff(!rst_n)
   live |-> !(peer_ready || (!is_bg && data_ready))) else $fatal(1,"another ready during Wave");
 assert property(@(posedge clk) disable iff(!rst_n)
   !program_busy && ret |-> live && (peer_ret ^ data_ret) && (peer_ret==owner))
     else $fatal(1,"misrouted return");
 assert property(@(posedge clk) disable iff(!rst_n)
   program_busy |-> !(host_busy || data_ctx || live)) else $fatal(1,"machine/host overlap");
 // A pre-grant withdrawal is legal on abort. Otherwise the fields of a
 // previously selected request must remain unchanged until acceptance.
 assert property(@(posedge clk) disable iff(!rst_n)
   held && !live && !ready && req && !is_bg && !program_busy
   |=> !($past(held_owner)?peer_req:data_req) ||
       ($stable({peer_sel,write_dir,request_half,bank,row,sr}) &&
        (!write_dir || $stable(payload)))) else $fatal(1,"stalled native fields changed");
endmodule
