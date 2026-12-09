// Single-port SXM program SRAM. Credit covers requests in flight and queued responses.
module lpu_sxm_local_imem #(parameter DEPTH=256, AW=DEPTH<=1?1:$clog2(DEPTH), CREDIT=4)(
 input wire clk,rst_n,wr,input wire [AW-1:0] waddr,input wire [95:0] wdata,
 input wire req,output wire req_ready,input wire [AW-1:0] raddr,input wire req_last,
 output wire valid,input wire ready,output wire [95:0] data,output wire last);
 logic [$clog2(CREDIT+1)-1:0] outstanding;
 wire pop=valid && ready, fire=req && req_ready;
 assign req_ready=!wr && (outstanding<CREDIT || pop);
 wire svalid;wire [95:0] sdata;logic slast;
 always_ff @(posedge clk or negedge rst_n)
   if(!rst_n)begin outstanding<=0;slast<=0;end
   else begin
     if(fire)slast<=req_last;
     case({fire,pop})
       2'b10:outstanding<=outstanding+1'b1;
       2'b01:outstanding<=outstanding-1'b1;
       default:;
     endcase
   end
 lpu_sram #(.DATA_WIDTH(96),.DEPTH(DEPTH),.ADDRESS_WIDTH(AW)) u_storage(
   .clk_i(clk),.rst_ni(rst_n),.cen_i(wr||fire),.wen_i(wr),.address_i(wr?waddr:raddr),
   .wdata_i(wdata),.rvalid_o(svalid),.rdata_o(sdata));
 lpu_fifo #(.DATA_WIDTH(97),.DEPTH(CREDIT)) u_response(
   .clk_i(clk),.rst_ni(rst_n),.enqueue_valid_i(svalid),.enqueue_ready_o(),
   .enqueue_data_i({slast,sdata}),.dequeue_valid_o(valid),.dequeue_ready_i(ready),
   .dequeue_data_o({last,data}),.level_o());
endmodule
