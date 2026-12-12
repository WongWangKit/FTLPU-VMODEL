// Each I-ring owns one ordered byte path. END closes only that lane; global
// completion also waits for the CSR's ring CQ and every physical relay.
module lpu_program_load_system import lpu_miu_cfg_pkg::*, lpu_program_load_pkg::*; #(
  parameter int M=6,F=52,MXMS=2,MEM_DEPTH=131072,MXM_DEPTH=65536,SXM_DEPTH=1024,VXM_DEPTH=1536,
  parameter bit VECTOR=1,localparam int NI=ni(M),IL=NI/2
)(
  input logic clk_i,rst_ni,clear_i,
  input logic [NI-1:0] cmd_valid,cmd_bad,input i_desc_t cmd[NI],output wire [NI-1:0] consume,completed,failed,
  input logic [63:0] events,output wire [NI-1:0][63:0] signal_evt,
  output wire [NI-1:0] av,input logic [NI-1:0] ar,output rd_req_t a[NI],
  input logic [NI-1:0] rv,output wire [NI-1:0] rr,input rd_rsp_t r[NI],
  output wire [NI-1:0] valid_o,input logic [NI-1:0] ready_i,output record_t [NI-1:0] rec_o,
  input logic [NI-1:0] chain_idle,route_fault,input logic rings_idle,input fault_t sink_fault,
  output logic [31:0] i_pending_bytes_o,output wire i_wait_o,program_load_complete_o,quiescent_o,
  output fault_t first_fault_o
);
  logic [NI-1:0] used,ended,quiet;
  logic [NI-1:0][31:0] bytes_left;
  fault_t [NI-1:0] fault;
  assign quiescent_o=rings_idle&&(&quiet);
  assign program_load_complete_o=quiescent_o&&(|used)&&((ended&used)==used)&&!first_fault_o.valid;
  assign i_wait_o=|(av&~ar);
  always_comb begin
    logic [35:0] n;n=0;
    for(int j=0;j<NI;j++)begin n+=bytes_left[j];if(cmd_valid[j]&&cmd[j].opcode==LOAD_IMEM)n+=cmd[j].bytes;end
    i_pending_bytes_o=|n[35:32]?'1:n[31:0];
  end
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)first_fault_o<='0;else if(clear_i)first_fault_o<='0;
    else if(!first_fault_o.valid&&sink_fault.valid)first_fault_o<=sink_fault;
    else if(!first_fault_o.valid)for(int j=NI-1;j>=0;j--)if(fault[j].valid)first_fault_o<=fault[j];
  end
  for(genvar i=0;i<NI;i++)begin:g_lane
    localparam int H=i/IL,L=i%IL;
    typedef enum logic [3:0] {EMPTY,SEND,WORDS,FLUSH,PRIME,RETIRE,COMPLETE,ABORTING,ERROR_CQ} st_t;
    st_t st;i_desc_t saved;wire i_desc_t d=cmd[i];
    wire sx=d.kind inside {PROGRAM_TARGET_SXM_TRANSPOSE,PROGRAM_TARGET_SXM_PERMUTE};
    wire vx=d.kind==PROGRAM_TARGET_VXM,mem=d.kind==PROGRAM_TARGET_MEM,mx=!sx&&!vx&&!mem;
    wire route_ok=d.hem==1'(H)&&owner(IL,d.kind,d.queue_id)==L&&d.kind<=8&&
      (vx?(VECTOR&&H==0&&d.queue_id<8):sx?(VECTOR&&d.queue_id==0):mem?(int'(d.queue_id)<2*F):(int'(d.queue_id)<MXMS));
    wire [31:0] depth=mem?MEM_DEPTH:mx?MXM_DEPTH:sx?SXM_DEPTH:VXM_DEPTH;
    wire [64:0] last_addr={1'b0,d.addr}+65'(d.bytes)-1'b1;
    wire image_ok=d.words!=0&&32'(d.base)+32'(d.words)<=depth&&d.fmt128==mx&&
      d.bytes==32'(d.words)*(mx?16:12)&&!last_addr[64];
    localparam int SEEN_BITS=2*F+5*MXMS+2+8;
    function automatic int key(input i_desc_t x);
      case(x.kind)
        PROGRAM_TARGET_MEM:return int'(x.queue_id);
        PROGRAM_TARGET_VXM:return 2*F+5*MXMS+2+int'(x.queue_id);
        PROGRAM_TARGET_SXM_TRANSPOSE:return 2*F+5*MXMS;
        PROGRAM_TARGET_SXM_PERMUTE:return 2*F+5*MXMS+1;
        default:return 2*F+(x.kind<=3?int'(x.kind)-1:int'(x.kind)-4)*MXMS+int'(x.queue_id);
      endcase
    endfunction
    logic [SEEN_BITS-1:0] seen;
    wire isload=d.opcode==LOAD_IMEM,isend=d.opcode==PROGRAM_LOADER_END;
    wire supported=isload||isend||d.opcode inside {WAIT_EVENT,SIGNAL_EVENT};
    wire [5:0] cmd_error=cmd_bad[i]?PROGRAM_FAULT_DMA_RESPONSE:
      (!supported||d.slot||(|d.reserved)||d.signal_id[6]||d.dep_id[6]||d.signal_id inside {8'hbe,8'hbf})?PROGRAM_FAULT_COMMAND:
      (ended[i]||first_fault_o.valid)?PROGRAM_FAULT_IMAGE_ORDER:
      (d.hem!=1'(H)||(isload&&!route_ok))?PROGRAM_FAULT_ROUTE:
      (isload&&!image_ok)?PROGRAM_FAULT_DESCRIPTOR:
      (isload&&seen[key(d)])?PROGRAM_FAULT_IMAGE_ORDER:PROGRAM_FAULT_NONE;
    assign consume[i]=st==EMPTY&&cmd_valid[i]&&(cmd_error!=0||!d.dep_id[7]||events[d.dep_id[5:0]]);
    wire load_fire=consume[i]&&isload&&cmd_error==0;
    wire start,cmd_ready,cmd_fire,burst_idle,burst_fault,path_fault,path_idle;
    wire [63:0] src;wire [31:0] bytes,keep;wire [255:0] data;wire v,ok,last;wire [5:0] code;
    wire [7:0] id;wire wv,wl;wire [3:0] ws;wire [12:0] wd;wire [16:0] wa;wire [127:0] word_data;
    wire active=!(st inside {EMPTY,COMPLETE,ERROR_CQ,ABORTING});
    wire bad=active&&(burst_fault||path_fault||route_fault[i]||first_fault_o.valid);
    assign fault[i]='{(consume[i]&&cmd_error!=0)||bad,(st==EMPTY?d.kind:saved.kind),
      (st==EMPTY?d.queue_id:saved.queue_id),st==EMPTY?cmd_error:burst_fault?PROGRAM_FAULT_DMA_RESPONSE:
      route_fault[i]?PROGRAM_FAULT_ROUTE:code};
    assign quiet[i]=(st==EMPTY)&&chain_idle[i]&&burst_idle;
    assign completed[i]=st inside {COMPLETE,ERROR_CQ};
    assign failed[i]=st==ERROR_CQ;
    assign signal_evt[i]=(st==COMPLETE&&saved.signal_id[7])?(64'b1<<saved.signal_id[5:0]):0;
    assign valid_o[i]=!burst_fault&&!path_fault&&((st==WORDS&&wv)||st==PRIME);
    assign rec_o[i]=st==PRIME?record_t'({1'b1,saved.hem,saved.kind,saved.queue_id,17'b0,4'b0,1'b0,128'b0}):
      record_t'({1'b0,wd,wa,ws,wl,word_data});
    lpu_program_read_burst burst(.clk_i,.rst_ni,.abort_i(st==ABORTING||path_fault),
      .start_i(start),.ready_o(cmd_ready),.src_i(src),.bytes_i(bytes),.ar_o(av[i]),.ar_ready_i(ar[i]),.req_o(a[i]),
      .r_i(rv[i]),.r_ready_o(rr[i]),.rsp_i(r[i]),.valid_o(v),.ready_i(ok),.data_o(data),.keep_o(keep),
      .last_o(last),.fault_o(burst_fault),.idle_o(burst_idle),.remaining_o(bytes_left[i]));
    lpu_program_load_path #(.IMEM_DEPTH(131072)) path(.clk_i,.rst_ni,.clear_i(clear_i||st==ABORTING),
      .ctrl_load_txn_valid_i(st==SEND),.ctrl_load_txn_ready_o(cmd_fire),.ctrl_load_txn_source_address_i(saved.addr),
      .ctrl_load_txn_byte_count_i(saved.bytes),.ctrl_load_txn_scope_i(2'(H)),
      .ctrl_load_txn_destination_i({saved.hem,saved.kind,saved.queue_id}),.ctrl_load_txn_format_i({1'b0,saved.fmt128}),
      .ctrl_load_txn_imem_base_address_i(saved.base),.ctrl_load_txn_image_first_i(1'b1),.ctrl_load_txn_image_last_i(1'b1),
      .ctrl_load_txn_expected_word_count_i(saved.words),.ctrl_load_txn_dma_id_i(8'(i)),
      .ddr_read_req_valid_o(start),.ddr_read_req_ready_i(cmd_ready),.ddr_read_req_address_o(src),.ddr_read_req_length_o(bytes),
      .ddr_read_req_id_o(id),.ddr_read_rsp_valid_i(v),.ddr_read_rsp_ready_o(ok),.ddr_read_rsp_data_i(data),
      .ddr_read_rsp_keep_i(keep),.ddr_read_rsp_last_i(last),.ddr_read_rsp_id_i(8'(i)),.ddr_read_rsp_error_i(1'b0),
      .load_word_valid_o(wv),.load_word_ready_i(st==WORDS&&ready_i[i]&&!burst_fault&&!path_fault),.load_word_data_o(word_data),
      .load_word_strb_o(ws),.load_word_scope_o(),.load_word_destination_o(wd),.load_word_imem_address_o(wa),
      .load_word_last_o(wl),.idle_o(path_idle),.generated_word_count_o(),.fault_o(path_fault),.fault_code_o(code));
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin st<=EMPTY;seen<=0;used[i]<=0;ended[i]<=0;saved<='0;end
      else if(clear_i)begin st<=EMPTY;seen<=0;used[i]<=0;ended[i]<=0;end
      else if(bad)st<=ABORTING;
      else case(st)
        EMPTY:if(consume[i])begin saved<=d;used[i]<=1;
          if(cmd_error!=0)st<=ERROR_CQ;
          else if(load_fire)begin seen[key(d)]<=1;st<=SEND;end
          else begin if(isend)ended[i]<=1;st<=COMPLETE;end
        end
        SEND:if(cmd_fire)st<=WORDS;
        WORDS:if(valid_o[i]&&ready_i[i]&&wl)st<=FLUSH;
        FLUSH:if(chain_idle[i]&&path_idle)st<=PRIME;
        PRIME:if(valid_o[i]&&ready_i[i])st<=RETIRE;
        RETIRE:if(chain_idle[i])st<=COMPLETE;
        COMPLETE,ERROR_CQ:st<=EMPTY;
        ABORTING:if(burst_idle)st<=ERROR_CQ;
        default:st<=ABORTING;
      endcase
  end
endmodule
