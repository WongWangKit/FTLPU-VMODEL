// One physical P link, one fixed native contact. Lane identifies transport,
// not SR. An arbitrary remote target requires an explicit MEM copy program.
module lpu_dma_peer_port import lpu_dma_abi_pkg::*, lpu_dma_topology_pkg::*; #(
  parameter int INDEX=0,T=4,F=52,ROWS=8192,parameter bit ENABLE=1
)(
  input logic clk_i,rst_ni,valid,bad,input p_desc_t desc,
  input logic [4*F-1:0] protect,readable,output logic [4*F-1:0] claim,
  output logic start_o,done,failed,busy,
  input logic link_drained,rx_valid,tx_ready,input logic [T*64-1:0] rx_data,
  output wire rx_ready,rx_credit,tx_valid,output wire [T*64-1:0] tx_data,
  output native_req_t ld,st,input native_rsp_t ld_rsp,st_rsp
);
  localparam int H=INDEX/2,SR=30+INDEX%2;
  typedef enum logic [1:0]{IDLE,ISSUE,WAIT_RET,REPORT} state_t;
  state_t state;
  wire ep_ready,result,error,ep_busy,req,wr;
  wire [6:0] bank;
  wire [14:0] row;
  wire [T*64-1:0] payload;
  logic [31:0] left;
  logic [14:0] ptr;
  wire send=desc.opcode==PEER_SEND;
  wire barrier=desc.opcode==PEER_BARRIER;
  wire [7:0] dest=H*2*F+desc.bank;
  wire illegal=!ENABLE||bad||desc.remote_node!=0||desc.hem!=H||desc.reserved!=0||
    desc.opcode>PEER_BARRIER||desc.dep_id[6]||desc.signal_id[6]||
    (barrier?desc.count!=0:(desc.bank>=2*F||desc.stream!=SR||desc.count==0||
    33'(desc.row)+33'(desc.count)>ROWS));
  wire allowed=barrier||!protect[dest]||(send&&readable[dest]);
  native_rsp_t rsp;
  always_comb begin
    claim=0;
    if(!barrier && ((start_o&&!illegal)||(state!=IDLE&&!failed)))claim[dest]=1;
    ld='{valid:req&&wr,ctx:1'b0,bank:bank,row:row,data:256'(payload)};
    st='{valid:req&&!wr,ctx:1'b0,bank:bank,row:row,data:'0};
    rsp=wr?ld_rsp:st_rsp;
  end
  // Fetch holds the descriptor through REPORT. Reserve once, before ISSUE.
  assign start_o=state==IDLE && valid && (illegal||allowed);
  assign done=state==REPORT;
  assign busy=state!=IDLE||ep_busy;
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin state<=IDLE;failed<=0;left<=0;ptr<=0;end
    else case(state)
      IDLE:if(start_o)begin
        left<=desc.count;ptr<=desc.row[14:0];failed<=illegal;
        state<=illegal?REPORT:ISSUE;
      end
      ISSUE:if(barrier)begin if(link_drained&&!ep_busy)state<=REPORT;end
            else if(ep_ready)state<=WAIT_RET;
      WAIT_RET:if(result)begin
        failed<=error;
        if(error||left==1)state<=REPORT;
        else begin left<=left-1;ptr<=ptr+1'b1;state<=ISSUE;end
      end
      REPORT:begin state<=IDLE;failed<=0;end
    endcase
  lpu_peer_subsystem #(.ENABLE_PEER(ENABLE),.T(T),.W(T*64),.NATIVE_MEM_ROWS(ROWS),
    .ACTIVE_MEM_COLUMNS(F)) u_peer_subsystem(
    .clk_i,.rst_ni,.permit(allowed),.peer_cmd_valid_i(state==ISSUE&&!barrier),.peer_send_i(send),.peer_hem_i(desc.hem),
    .peer_bank_i(desc.bank),.peer_row_i(ptr),.peer_sr_i(desc.stream),.peer_lane_i(desc.lane),
    .peer_result_ready_i(state==WAIT_RET),.peer_cmd_ready_o(ep_ready),.peer_result_o(result),
    .peer_error_o(error),.peer_result_sr_o(),.peer_busy_o(ep_busy),.peer_result_lane_o(),
    .peer_rx_valid_i(rx_valid),.peer_rx_data_i(rx_data),.peer_tx_ready_i(tx_ready),
    .peer_tx_valid_o(tx_valid),.peer_tx_data_o(tx_data),.peer_rx_ready_o(rx_ready),
    .peer_rx_credit_o(rx_credit),.peer_req(req),.peer_write(wr),.peer_hem(),.peer_bank(bank),
    .peer_row(row),.peer_payload(payload),.peer_ready(rsp.ready),.peer_return(rsp.ret[0]),
    .native_err(rsp.err[0]),.mem_q(rsp.data[T*64-1:0]));
endmodule
