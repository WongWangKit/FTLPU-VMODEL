// Physically disjoint write domains. A bank's payload and handshake are wired
// to a single lane at elaboration; a bad destination is never forwarded.
module lpu_program_distribute_system import lpu_program_load_pkg::*; #(
  parameter int M=6,F=52,MXMS=2,parameter bit VECTOR=1,
  localparam int NI=lpu_dma_abi_pkg::ni(M),IL=NI/2
)(
  input logic clk_i,rst_ni,clear_i,
  input logic [NI-1:0] valid_i,output wire [NI-1:0] ready_o,
  input record_t [NI-1:0] rec_i,
  output wire [207:0] bank_valid_o,input logic [207:0] bank_ready_i,
  output record_t [NI*7-1:0] region_o,
  output wire [NI-1:0] outer_valid_o,input logic [NI-1:0] outer_ready_i,
  output record_t [NI-1:0] outer_o,
  output wire [IL-1:0] vx_valid_o,input logic [IL-1:0] vx_ready_i,
  output record_t [IL-1:0] vx_o,
  output wire [NI-1:0] idle_o,fault_o,
  output ack_t [NI-1:0][8:0] ack_o,
  output wire [NI-1:0] qwrite,qlast,input logic [NI-1:0] qready,qerr,
  output wire [NI-1:0][7:0] qid,output wire [NI-1:0][8:0] qaddr,
  output wire [NI-1:0][95:0] qdata
);
  for(genvar i=0;i<NI;i++)begin:g_lane
    localparam int H=i/IL,L=i%IL;
    wire record_t r=rec_i[i];
    wire [3:0] k=r.dest[11:8];wire [7:0] idx=r.dest[7:0];
    wire central=k==PROGRAM_TARGET_VXM;
    wire sx=k inside {PROGRAM_TARGET_SXM_TRANSPOSE,PROGRAM_TARGET_SXM_PERMUTE};
    wire ctrl=k==PROGRAM_TARGET_QCTL;
    wire legal_idx=ctrl?(qctl_route(1'(H),idx,2*F,MXMS)&&!r.prime&&r.strb==7&&r.addr<512):
      central?(VECTOR&&H==0&&idx<8):sx?(VECTOR&&idx==0):
      (k==PROGRAM_TARGET_MEM)?int'(idx)<2*F:(k<=PROGRAM_TARGET_MXM_BACKEND&&int'(idx)<MXMS);
    wire legal=r.dest[12]==1'(H)&&owner(IL,k,idx)==L&&legal_idx;
    logic bad;wire chain_ready,chain_idle,chain_fault;
    assign qwrite[i]=valid_i[i]&&legal&&ctrl&&!bad;
    assign qid[i]=idx;
    assign qaddr[i]=r.addr[8:0];
    assign qdata[i]=r.data[95:0];
    assign qlast[i]=r.last;
    wire reject=(valid_i[i]&&!legal)||(qwrite[i]&&qready[i]&&qerr[i]);
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)bad<=0;else if(clear_i)bad<=0;else if(reject)bad<=1;
    assign fault_o[i]=bad||chain_fault||reject;
    assign ready_o[i]=!bad&&(!legal|| (ctrl?qready[i]:central?vx_ready_i[L]:chain_ready));
    if(H==0)begin assign vx_valid_o[L]=valid_i[i]&&legal&&central&&!bad;assign vx_o[L]=r;end
    wire [103:0] v,br;
    for(genvar q=0;q<104;q++)begin
      if(q%IL==L)begin assign bank_valid_o[H*104+q]=v[q];assign br[q]=bank_ready_i[H*104+q];end
      else assign br[q]=0;
    end
    wire [6:0] pr,last;wire [6:0][12:0] dest;wire [6:0][16:0] a;
    wire [6:0][3:0] s;wire [6:0][127:0] d;
    // A downstream handshake is sampled at the actual destination edge.
    // The next cycle's sticky sink fault vetoes the corresponding ACK.
    // Separate feedback per stop: A and B may reach different sinks together.
    ack_t [8:0] commit;
    for(genvar g=0;g<7;g++)begin:g_stop
      localparam int COUNT=g==6?8:16;
      assign region_o[i*7+g]='{pr[g],dest[g],a[g],s[g],last[g],d[g]};
      assign commit[g]='{|(v[g*16+:COUNT]&br[g*16+:COUNT]),pr[g],last[g],dest[g],a[g]};
    end
    wire record_t tail=outer_o[i];
    assign commit[7]='{outer_valid_o[i]&&outer_ready_i[i],tail.prime,tail.last,tail.dest,tail.addr};
    assign commit[8]='{valid_i[i]&&ready_o[i]&&legal&&(ctrl||central)&&!reject,r.prime,r.last,r.dest,r.addr};
    logic ack_busy;
    always_comb begin
      ack_busy=0;
      for(int sidx=0;sidx<9;sidx++)ack_busy|=ack_o[i][sidx].valid;
    end
    assign idle_o[i]=chain_idle&&!ack_busy;
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)ack_o[i]<='0;else if(clear_i)ack_o[i]<='0;else ack_o[i]<=commit;
    lpu_program_distribute_relay_chain #(.BUFFER_DEPTH(2),.HEMISPHERE_ID(H),
      .MXM_INSTANCES_PER_HEMISPHERE(MXMS)) relay(
      .clk_i,.rst_ni(rst_ni&&!clear_i),.distributor_record_valid_i(valid_i[i]&&legal&&!central&&!ctrl&&!bad),
      .distributor_record_ready_o(chain_ready),.distributor_record_control_i(r.prime),
      .distributor_record_data_i(r.data),.distributor_record_strb_i(r.strb),.distributor_record_scope_i(2'(H)),
      .distributor_record_destination_i(r.dest),.distributor_record_imem_address_i(r.addr),.distributor_record_last_i(r.last),
      .mem_endpoint_valid_o(v),.mem_endpoint_ready_i(br),.mem_endpoint_control_o(pr),.mem_endpoint_data_o(d),
      .mem_endpoint_strb_o(s),.mem_endpoint_scope_o(),.mem_endpoint_destination_o(dest),
      .mem_endpoint_imem_address_o(a),.mem_endpoint_last_o(last),.outer_endpoint_valid_o(outer_valid_o[i]),
      .outer_endpoint_ready_i(outer_ready_i[i]),.outer_endpoint_control_o(outer_o[i].prime),
      .outer_endpoint_data_o(outer_o[i].data),.outer_endpoint_strb_o(outer_o[i].strb),.outer_endpoint_scope_o(),
      .outer_endpoint_destination_o(outer_o[i].dest),.outer_endpoint_imem_address_o(outer_o[i].addr),
      .outer_endpoint_last_o(outer_o[i].last),.relay_level_o(),.idle_o(chain_idle),.fault_o(chain_fault),.fault_code_o());
  end
endmodule
