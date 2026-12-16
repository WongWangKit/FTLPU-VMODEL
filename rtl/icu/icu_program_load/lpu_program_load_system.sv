// Each I-ring owns one ordered byte path. END closes only that lane; global
// completion also waits for the CSR's ring CQ and every physical relay.
module lpu_program_load_system import lpu_miu_cfg_pkg::*, lpu_program_load_pkg::*; #(
  parameter int M=6,F=52,MXMS=2,MEM_DEPTH=131072,MXM_DEPTH=65536,SXM_DEPTH=1024,VXM_DEPTH=1536,
  parameter int OUTSTANDING=8,RX=128,
  parameter bit VECTOR=1,ENABLE_QCTL=1,localparam int NI=ni(M),IL=NI/2
)(
  input logic clk_i,rst_ni,clear_i,
  input logic [NI-1:0] cmd_valid,cmd_bad,input i_desc_t cmd[NI],output wire [NI-1:0] consume,completed,failed,
  input logic [63:0] events,output wire [NI-1:0][63:0] signal_evt,
  output wire [NI-1:0] av,input logic [NI-1:0] ar,output rd_req_t a[NI],
  input logic [NI-1:0] rv,output wire [NI-1:0] rr,input rd_rsp_t r[NI],
  output wire [NI-1:0] valid_o,input logic [NI-1:0] ready_i,output record_t [NI-1:0] rec_o,
  input logic [NI-1:0] chain_idle,route_fault,input logic rings_idle,input fault_t sink_fault,
  output logic [31:0] i_pending_bytes_o,output wire i_wait_o,program_load_complete_o,quiescent_o,
  input ack_t [NI-1:0][8:0] ack_i,
  output wire [NI-1:0][7:0] retire_id,output wire [NI-1:0] isolated_o,
  output fault_t first_fault_o
);
  logic [NI-1:0] used,ended,quiet;
  logic [NI-1:0][31:0] bytes_left;
  fault_t [NI-1:0] fault;
  assign quiescent_o=rings_idle&&(&quiet);
  assign program_load_complete_o=quiescent_o&&!(|isolated_o)&&!sink_fault.valid&&(|used)&&((ended&used)==used)&&!first_fault_o.valid;
  assign i_wait_o=|(av&~ar);
  always_comb begin
    logic [35:0] n;n=0;
    for(int j=0;j<NI;j++)begin n+=bytes_left[j];if(cmd_valid[j]&&(cmd[j].opcode inside {LOAD_IMEM,LOAD_QCTL}))n+=cmd[j].bytes;end
    i_pending_bytes_o=|n[35:32]?'1:n[31:0];
  end
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)first_fault_o<='0;else if(clear_i)first_fault_o<='0;
    else if(!first_fault_o.valid&&sink_fault.valid)first_fault_o<=sink_fault;
    else if(!first_fault_o.valid)for(int j=NI-1;j>=0;j--)if(fault[j].valid)first_fault_o<=fault[j];
  end
  for(genvar i=0;i<NI;i++)begin:g_lane
    localparam int H=i/IL,L=i%IL;
    // Only one segment can occupy the single-slot sinks. A clear is
    // legal only after CQ, outstanding requests, relay and ACKs all drain.
    wire i_desc_t d=cmd[i];
    wire ctl=d.opcode==LOAD_QCTL;
    wire sx=d.kind inside {PROGRAM_TARGET_SXM_TRANSPOSE,PROGRAM_TARGET_SXM_PERMUTE};
    wire vx=d.kind==PROGRAM_TARGET_VXM,mem=d.kind==PROGRAM_TARGET_MEM,mx=!sx&&!vx&&!mem&&!ctl;
    wire route_ok=d.hem==1'(H)&&owner(IL,d.kind,d.queue_id)==L&&
      (ctl?(ENABLE_QCTL&&d.kind==PROGRAM_TARGET_QCTL&&qctl_route(d.hem,d.queue_id,2*F,MXMS)):
       d.kind<=PROGRAM_TARGET_MXM_BACKEND&&(vx?(VECTOR&&H==0&&d.queue_id<8):
       sx?(VECTOR&&d.queue_id==0):mem?(int'(d.queue_id)<2*F):(int'(d.queue_id)<MXMS)));
    wire [31:0] depth=ctl?512:mem?MEM_DEPTH:mx?MXM_DEPTH:sx?SXM_DEPTH:VXM_DEPTH;
    wire [64:0] last_addr={1'b0,d.addr}+65'(d.bytes)-1'b1;
    wire image_ok=d.words!=0&&(!ctl||d.words<=16)&&32'(d.base)+32'(d.words)<=depth&&d.fmt128==mx&&
      d.bytes==32'(d.words)*(mx?16:12)&&!last_addr[64];
    localparam int QBASE=2*F+5*MXMS+2+8;
    function automatic int key(input i_desc_t x);
      case(x.kind)
        PROGRAM_TARGET_MEM:return int'(x.queue_id);
        PROGRAM_TARGET_VXM:return 2*F+5*MXMS+2+int'(x.queue_id);
        PROGRAM_TARGET_SXM_TRANSPOSE:return 2*F+5*MXMS;
        PROGRAM_TARGET_SXM_PERMUTE:return 2*F+5*MXMS+1;
        PROGRAM_TARGET_QCTL:return QBASE+int'(x.queue_id);
        default:return 2*F+(x.kind<=3?int'(x.kind)-1:int'(x.kind)-4)*MXMS+int'(x.queue_id);
      endcase
    endfunction
    logic [QBASE+228-1:0] seen;
    logic [1:0] live,unsent,primed,finished;
    logic head,tail,hold_word,hold_prime,held_target;
    i_desc_t image[2];
    logic [1:0][15:0] sent,written;
    wire i_desc_t oldest=image[head];
    wire isload=d.opcode==LOAD_IMEM||ctl,isend=d.opcode==END_PROGRAM;
    wire supported=isload||isend||d.opcode inside {WAIT_EVENT,SIGNAL_EVENT};
    wire poison=first_fault_o.valid||isolated_o[i];
    wire [5:0] cmd_error=cmd_bad[i]?PROGRAM_FAULT_DMA_RESPONSE:
      (!supported||d.slot||(|d.reserved)||d.signal_id[6]||d.dep_id[6]||d.signal_id inside {8'hbe,8'hbf})?PROGRAM_FAULT_COMMAND:
      (ended[i]||poison)?PROGRAM_FAULT_IMAGE_ORDER:
      (d.hem!=1'(H)||(isload&&!route_ok))?PROGRAM_FAULT_ROUTE:
      (isload&&!image_ok)?PROGRAM_FAULT_DESCRIPTOR:
      (isload&&seen[key(d)])?PROGRAM_FAULT_IMAGE_ORDER:PROGRAM_FAULT_NONE;

    wire start,cmd_ready,cmd_fire,burst_idle,burst_fault,path_fault,path_idle;
    wire [63:0] src;wire [31:0] bytes,keep;wire [255:0] data;wire v,ok,last;wire [5:0] code;
    wire [7:0] id,rid,fault_tag;wire wv,wl;wire [3:0] ws;wire [12:0] wd;wire [16:0] wa;wire [127:0] word_data;
    wire feed=unsent[head]?head:!head;
    wire i_desc_t send_desc=image[feed];
    wire feed_valid=(|unsent)&&!poison;
    // Control records, bad descriptors and END serialize at the head.
    // They cannot overtake A, and no fetch can pass an unmet dependency.
    wire bypass=isload&&cmd_error==0&&(oldest.opcode inside {LOAD_IMEM,LOAD_QCTL});
    assign consume[i]=cmd_valid[i]&&!clear_i&&!live[tail]&&(!live[head]||bypass)&&
      (cmd_error!=0||!d.dep_id[7]||events[d.dep_id[5:0]]);
    wire load_fire=consume[i]&&isload&&cmd_error==0;

    wire [1:0] need_prime;
    wire [12:0] destination[2];
    for(genvar c=0;c<2;c++)begin
      assign destination[c]={image[c].hem,image[c].kind,image[c].queue_id};
      assign need_prime[c]=live[c]&&!primed[c]&&image[c].opcode==LOAD_IMEM&&
                           written[c]==image[c].words&&image[c].words!=0;
    end
    wire pick=hold_prime?held_target:need_prime[head]?head:!head;
    wire prime=(|need_prime)&&!hold_word;
    wire word_ctx=wd==destination[head]?head:!head;
    wire write_error=wv&&(!live[word_ctx]||wd!=destination[word_ctx]||
      sent[word_ctx]>=image[word_ctx].words||wa!=image[word_ctx].base+sent[word_ctx]||
      wl!=(sent[word_ctx]+1'b1==image[word_ctx].words));
    // Do not feed combinational reassembly checks back into word-FIFO
    // ready. Only previously queued, checked words can leave this edge.
    assign valid_o[i]=!poison&&!sink_fault.valid&&!burst_fault&&!write_error&&(prime||wv);
    assign rec_o[i]=prime?record_t'({1'b1,destination[pick],17'b0,4'b0,1'b0,128'b0}):
      record_t'({1'b0,wd,wa,ws,wl,word_data});
    wire fire=valid_o[i]&&ready_i[i];
    wire word_take=fire&&!prime;
    logic ack_error,ack_target;
    logic [1:0] commit,prime_ack;
    always_comb begin
      commit=0;prime_ack=0;ack_error=0;ack_target=head;
      for(int j=0;j<9;j++)begin
        ack_t k;logic c;
        k=ack_i[i][j];c=k.dest==destination[head]?head:!head;
        if(k.valid)begin
          if(!ack_error&&live[c]&&k.dest==destination[c])ack_target=c;
          if(!live[c]||k.dest!=destination[c]||finished[c])ack_error=1;
          else if(k.prime)begin
            if(!primed[c]||prime_ack[c]||k.last||k.addr!=0||written[c]!=image[c].words)ack_error=1;
            prime_ack[c]=1;
          end else begin
            if(commit[c]||written[c]>=sent[c]||k.addr!=image[c].base+written[c]||
               k.last!=(written[c]+1'b1==image[c].words))ack_error=1;
            commit[c]=1;
          end
        end
      end
      for(int c=0;c<2;c++)if(live[c]&&chain_idle[i]&&
        (sent[c]!=written[c]||(primed[c]&&!finished[c])))begin
        ack_error=1;ack_target=1'(c);
      end
    end
    wire bad=burst_fault||path_fault||route_fault[i]||ack_error||write_error;
    wire malformed=consume[i]&&cmd_error!=0;
    wire [5:0] cause=burst_fault?PROGRAM_FAULT_DMA_RESPONSE:
      route_fault[i]?PROGRAM_FAULT_ROUTE:path_fault?code:PROGRAM_FAULT_COMMIT;
    wire fault_ctx=burst_fault?fault_tag[0]:route_fault[i]&&valid_o[i]?(prime?pick:word_ctx):
                   ack_error?ack_target:write_error?word_ctx:head;
    wire i_desc_t culprit=malformed?d:image[fault_ctx];
    assign fault[i]='{malformed||bad,culprit.kind,culprit.queue_id,malformed?cmd_error:cause};
    wire drained=chain_idle[i]&&burst_idle&&path_idle;
    assign quiet[i]=!clear_i&&!(|live)&&drained&&!cmd_valid[i];
    assign completed[i]=live[head]&&(poison?drained:
                        finished[head]&&!bad&&!sink_fault.valid);
    assign failed[i]=completed[i]&&poison;
    assign retire_id[i]=(completed[i]&&oldest.signal_id[7])?oldest.signal_id:0;
    assign signal_evt[i]=(completed[i]&&!poison&&oldest.signal_id[7])?(64'b1<<oldest.signal_id[5:0]):0;

    lpu_program_read_burst #(.OUTSTANDING(OUTSTANDING),.RX(RX)) burst(
      .clk_i,.rst_ni,.abort_i(poison),.isolated_o(isolated_o[i]),.id_i(id),.id_o(rid),.fault_tag_o(fault_tag),
      .start_i(start),.ready_o(cmd_ready),.src_i(src),.bytes_i(bytes),.ar_o(av[i]),.ar_ready_i(ar[i]),.req_o(a[i]),
      .r_i(rv[i]),.r_ready_o(rr[i]),.rsp_i(r[i]),.valid_o(v),.ready_i(ok),.data_o(data),.keep_o(keep),
      .last_o(last),.fault_o(burst_fault),.idle_o(burst_idle),.remaining_o(bytes_left[i]));
    lpu_program_load_path #(.IMEM_DEPTH(131072),.CONFIG_FIFO_DEPTH(2),
      .DMA_OUTSTANDING_DEPTH(2),.DMA_RX_FIFO_DEPTH(2)) path(.clk_i,.rst_ni,.clear_i(clear_i||poison),
      .ctrl_load_txn_valid_i(feed_valid),.ctrl_load_txn_ready_o(cmd_fire),.ctrl_load_txn_source_address_i(send_desc.addr),
      .ctrl_load_txn_byte_count_i(send_desc.bytes),.ctrl_load_txn_scope_i(2'(H)),
      .ctrl_load_txn_destination_i({send_desc.hem,send_desc.kind,send_desc.queue_id}),.ctrl_load_txn_format_i({1'b0,send_desc.fmt128}),
      .ctrl_load_txn_imem_base_address_i(send_desc.base),.ctrl_load_txn_image_first_i(1'b1),.ctrl_load_txn_image_last_i(1'b1),
      .ctrl_load_txn_expected_word_count_i(send_desc.words),.ctrl_load_txn_dma_id_i({7'b0,feed}),
      .ddr_read_req_valid_o(start),.ddr_read_req_ready_i(cmd_ready),.ddr_read_req_address_o(src),.ddr_read_req_length_o(bytes),
      .ddr_read_req_id_o(id),.ddr_read_rsp_valid_i(v),.ddr_read_rsp_ready_o(ok),.ddr_read_rsp_data_i(data),
      .ddr_read_rsp_keep_i(keep),.ddr_read_rsp_last_i(last),.ddr_read_rsp_id_i(rid),.ddr_read_rsp_error_i(1'b0),
      .load_word_valid_o(wv),.load_word_ready_i(word_take),.load_word_data_o(word_data),
      .load_word_strb_o(ws),.load_word_scope_o(),.load_word_destination_o(wd),.load_word_imem_address_o(wa),
      .load_word_last_o(wl),.idle_o(path_idle),.generated_word_count_o(),.fault_o(path_fault),.fault_code_o(code));
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin hold_prime<=0;held_target<=0;end
      else if(clear_i)hold_prime<=0;
      else begin
        hold_prime<=valid_o[i]&&prime&&!ready_i[i];
        held_target<=pick;
      end
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin
        live<=0;head<=0;tail<=0;unsent<=0;hold_word<=0;seen<=0;used[i]<=0;ended[i]<=0;
        image[0]<='0;image[1]<='0;sent<=0;written<=0;primed<=0;finished<=0;
      end else if(clear_i)begin
        live<=0;head<=0;tail<=0;unsent<=0;hold_word<=0;seen<=0;used[i]<=0;ended[i]<=0;
      end else begin
        if(consume[i])begin
          live[tail]<=1;image[tail]<=d;tail<=!tail;unsent[tail]<=load_fire;
          sent[tail]<=0;written[tail]<=0;primed[tail]<=0;finished[tail]<=!isload&&cmd_error==0;
          used[i]<=1;
          if(isend&&cmd_error==0)ended[i]<=1;
          if(load_fire)seen[key(d)]<=1;
        end
        if(feed_valid&&cmd_fire)unsent[feed]<=0;
        hold_word<=valid_o[i]&&!prime&&!ready_i[i];
        if(word_take)sent[word_ctx]<=sent[word_ctx]+1'b1;
        if(fire&&prime)primed[pick]<=1;
        if(!poison&&!bad&&!sink_fault.valid)for(int c=0;c<2;c++)begin
          if(commit[c])begin
            written[c]<=written[c]+1'b1;
            if(image[c].opcode==LOAD_QCTL&&written[c]+1'b1==image[c].words)finished[c]<=1;
          end
          if(prime_ack[c])finished[c]<=1;
        end
        if(completed[i])begin live[head]<=0;unsent[head]<=0;head<=!head;end
      end
  end
endmodule
