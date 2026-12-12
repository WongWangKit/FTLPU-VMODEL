// Translate one byte interval into aligned, in-order MIU bursts. RLAST is
// checked per burst; the transfer path sees LAST only on the final payload.
module lpu_program_read_burst import lpu_miu_cfg_pkg::*; (
  input logic clk_i,rst_ni,abort_i,
  input logic start_i, output logic ready_o,input logic [63:0] src_i,input logic [31:0] bytes_i,
  output logic ar_o,input logic ar_ready_i,output rd_req_t req_o,
  input logic r_i,output logic r_ready_o,input rd_rsp_t rsp_i,
  output logic valid_o,input logic ready_i,output logic [255:0] data_o,
  output logic [31:0] keep_o,output logic last_o,output logic fault_o,idle_o,
  output logic [31:0] remaining_o
);
  typedef enum logic [1:0] {IDLE,ADDRESS,DATA,DRAIN} state_t;
  state_t state;
  logic [63:0] addr;logic [4:0] skip;logic [7:0] left;
  logic [31:0] remain;logic [5:0] useful;
  wire [32:0] beats=(33'(remain)+skip+31)>>5;
  wire [7:0] n=8'(burst_beats(addr,beats[31:0]));
  assign remaining_o=remain;
  assign idle_o=state==IDLE;
  assign ready_o=idle_o&&!abort_i;
  assign ar_o=state==ADDRESS;
  assign req_o='{addr,n-8'd1};
  assign useful=remain<32-int'(skip)?6'(remain):6'd32-{1'b0,skip};
  assign data_o=rsp_i.data>>(8*skip);
  assign keep_o=32'hffff_ffff>>(32-useful);
  assign last_o=remain==useful;
  wire bad=(rsp_i.resp!=0)||(rsp_i.last!=(left==1));
  assign valid_o=state==DATA&&r_i&&!abort_i&&!bad;
  assign r_ready_o=state==DRAIN||(state==DATA&&(abort_i||bad||ready_i));
  assign fault_o=state==DATA&&r_i&&bad;
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin state<=IDLE;remain<=0;skip<=0;addr<=0;left<=0;end
    else case(state)
      IDLE:if(start_i&&ready_o)begin addr<={src_i[63:5],5'd0};skip<=src_i[4:0];remain<=bytes_i;state<=ADDRESS;end
      // The request, once offered, remains stable even if the epoch fails.
      ADDRESS:if(ar_ready_i)begin left<=n;state<=abort_i?DRAIN:DATA;end
      DATA:if(r_i&&r_ready_o)begin
        if(abort_i||bad)begin remain<=0;state<=rsp_i.last?IDLE:DRAIN;end
        else begin skip<=0;addr<=addr+32;remain<=remain-useful;left<=left-1'b1;
          if(rsp_i.last)state<=last_o?IDLE:ADDRESS;
        end
      end else if(abort_i)state<=DRAIN;
      DRAIN:if(r_i&&rsp_i.last)begin state<=IDLE;remain<=0;end
    endcase
  end
endmodule
