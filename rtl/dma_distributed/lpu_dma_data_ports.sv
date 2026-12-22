module lpu_dma_data_ports import lpu_dma_abi_pkg::*,lpu_dma_topology_pkg::*; #(
  parameter int T=4,F=52,ROWS=8192,parameter bit ARM=0,
  parameter int O_R=24,O_W=16
)(
  input logic clk_i,rst_ni,
  input logic [15:0] valid,bad,input d_desc_t desc[16],
  output logic [15:0] take,completed,failed,isolated,busy,
  output logic [15:0][7:0] signal_id,
  input mc_in_t axi_i[16],output mc_out_t axi_o[16],
  output native_req_t ld[16],st[16],input native_rsp_t ld_rsp[16],st_rsp[16],
  input logic enabled,wr,input logic [15:0] wa,ra,input logic [31:0] wd,
  output logic wbad,rbad,output logic [31:0] rd,
  input logic [4*F-1:0] inflight,external_claim,reader_mask,reader_enter,
  input logic reader_fault,output logic [1:0] page_free,input logic [1:0] page_credit,output wire page_watch,
  output logic [4*F-1:0] protect,readable
);
  logic [15:0] accepted,offer,invalid,child,hold,taken,done,err,engine_busy,
               page_done,child_done,slot,port_done,port_err;
  logic [15:0][7:0] seg_done,sig;
  logic [15:0][31:0] first_fault;
  logic page_rbad;
  logic [31:0] page_rd;
  wire fault_read=ra>='h2890&&ra<='h28cc&&ra[1:0]==0;
  assign rd=fault_read?first_fault[4'((ra-'h2890)>>2)]:page_rd;
  assign rbad=!fault_read&&page_rbad;
  logic [7:0] segment_id,expert_signal;
  logic [1:0] abort_page;
  logic [63:0] cycle_no;
  logic [15:0][2*F-1:0] occupied;
  logic [4*F-1:0] ports;
  d_desc_t command[16];
  always_comb begin
    ports=0;
    for(int i=0;i<16;i++)ports[(i/8)*2*F+:2*F]|=occupied[i];
  end
  lpu_dma_weight_page_manager #(.T(T),.F(F),.ROWS(ROWS),.ARM(ARM)) pages(
    .clk_i,.rst_ni,.enabled,.wr,.wa,.ra,.wd,.wbad,.rbad(page_rbad),.rd(page_rd),.inflight,.external_claim,
    .occupied(ports),.reader_mask,.reader_enter,.reader_fault,.page_free,.page_credit,.page_watch,
    .protect,.readable,.valid,.bad,.engine_busy,.accepted,.page_done,.child_done,
    .port_err,.slot,.seg_done,.desc,.abort_page,.cycle_no,.offer,.invalid,.child,.hold,.taken,
    .done,.failed(err),.segment_id,.signal_id(expert_signal),.command);
  assign busy=hold|engine_busy;
  assign take=taken|(accepted&~child);
  assign completed=done|(port_done&~child_done);
  assign failed=err|(port_err&~child_done);
  for(genvar i=0;i<16;i++)begin:g_port
    assign signal_id[i]=done[i]?expert_signal:sig[i];
    lpu_dma_data_port #(.T(T),.F(F),.ROWS(ROWS),.PORT_NO(i),.O_R(O_R),.O_W(O_W)) port_i(
      .clk_i,.rst_ni,.valid(offer[i]),.bad(invalid[i]),.child(child[i]),.d(command[i]),
      .segment(segment_id),.abort_page,.cycle_no,.take(accepted[i]),.completed(port_done[i]),
      .failed(port_err[i]),.isolated(isolated[i]),.busy(engine_busy[i]),.signal_id(sig[i]),
      .seg_done(seg_done[i]),.child_done(child_done[i]),.page_done(page_done[i]),.slot(slot[i]),
      .occupied(occupied[i]),.first_fault(first_fault[i]),.axi_i(axi_i[i]),.axi_o(axi_o[i]),
      .ld(ld[i]),.st(st[i]),.ld_rsp(ld_rsp[i]),.st_rsp(st_rsp[i]));
  end
endmodule
