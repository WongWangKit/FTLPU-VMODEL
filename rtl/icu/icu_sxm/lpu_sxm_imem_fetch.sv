// One sealed image per PRIME. SRAM credit stalls request issuance, never advances its address.
module lpu_sxm_imem_fetch #(parameter DEPTH=256, AW=DEPTH<=1?1:$clog2(DEPTH), CW=$clog2(DEPTH+1))(
 input wire clk,rst_n,start,input wire [AW-1:0] base,input wire [CW-1:0] count,
 output wire req,input wire req_ready,output logic [AW-1:0] addr,output wire last,
 input wire rsp_valid,output wire rsp_ready,input wire [95:0] rsp_data,input wire rsp_last,
 output wire word_valid,input wire word_ready,output wire [95:0] word_data,output wire word_last,
 output logic fault);
 logic [CW-1:0] left,returns;
 assign req=left!=0 && !fault;assign last=left==1;
 assign word_valid=rsp_valid && returns!=0 && !fault;
 assign rsp_ready=word_ready && returns!=0 && !fault;
 assign word_data=rsp_data;assign word_last=rsp_last;
 always_ff @(posedge clk or negedge rst_n)
   if(!rst_n)begin left<=0;returns<=0;addr<=0;fault<=0;end
   else if(start)begin
     if(left!=0 || returns!=0 || count==0 || {1'b0,base}+count>DEPTH)fault<=1;
     else begin addr<=base;left<=count;returns<=count;end
   end else begin
     if(req && req_ready)begin addr<=addr+1'b1;left<=left-1'b1;end
     if(rsp_valid && (returns==0 || rsp_last!=(returns==1)))fault<=1;
     if(rsp_valid && rsp_ready)returns<=returns-1'b1;
   end
endmodule
