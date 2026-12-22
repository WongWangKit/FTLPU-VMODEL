module lpu_top #(
    parameter bit ENABLE_SOC_ARM_CTRL=lpu_dma_abi_pkg::ENABLE_SOC_ARM_CTRL,
    localparam int M=6,NI=4,
	// 0 selects the native target depth. Explicit smaller simulation depths
	// remain possible without changing packed instruction geometry.
	parameter integer MEM_DEPTH_ROWS = 0,
    parameter integer T = lpu_pkg::TILE_ROWS,
	parameter integer ACTIVE_MEM_COLUMNS = lpu_pkg::mem_slices_per_side_for_tiles(T),
	parameter integer MXM_ACCUMULATOR_BLOCK_COUNT = lpu_pkg::MXM_ACCUMULATOR_BLOCK_COUNT,
    localparam integer DMA_VECTOR_BYTES = lpu_pkg::vector_bytes_for_tiles(T),
    localparam integer PROGRAM_MXMS_PER_HEMISPHERE=lpu_pkg::mxms_per_hemisphere(T),
	// Packed image ABI is independent of reduced physical test SRAM depth.
	parameter integer PACKED_MEM_ROW_BITS=$clog2(lpu_pkg::bank_rows_for_tiles(T)),
	parameter integer DMA_RT=lpu_pkg::dma_mixed_rt(DMA_VECTOR_BYTES),
	parameter integer DMA_Q=lpu_pkg::dma_mixed_q(DMA_VECTOR_BYTES),
	parameter integer PROGRAM_MEM_IMEM_DEPTH = lpu_pkg::dma_mixed_mem_imem_depth(DMA_VECTOR_BYTES),
	parameter integer PROGRAM_MXM_IMEM_DEPTH = lpu_pkg::dma_mixed_mxm_imem_depth(DMA_VECTOR_BYTES),
	parameter integer PROGRAM_VXM_IMEM_DEPTH = DMA_VECTOR_BYTES==16 ? 256 : 1536,
	parameter integer PROGRAM_SXM_IMEM_DEPTH = 1024,
	parameter integer PROGRAM_ACTIVE_CONTEXTS = 4,
	parameter bit PRODUCT_PROFILE = 1'b1,
    parameter bit ENABLE_PEER = 1'b1,
	parameter bit ENABLE_QCTL = PRODUCT_PROFILE,
	parameter bit ENABLE_STATIC_WEIGHTS = PRODUCT_PROFILE,
	parameter bit ENABLE_SXM_VXM_EXECUTION = 1'b1,
    parameter integer QCTL_QUEUE_COUNT = 228,
    parameter bit ENABLE_I_REARM_PUSH = 1'b0
) (

    // Static VXM LUT broadcast; sampled on clk_i, independent of the issue calendar.
    input tri0 lut_config_valid_i,
    input wire [1:0] lut_config_bank_i,
    input wire [15:0] lut_config_input_min_i,
    input wire [15:0] lut_config_segment_width_i,
    input tri0 lut_write_valid_i,
    input wire [1:0] lut_write_bank_i,
    input wire [5:0] lut_write_address_i,
    input wire [15:0] lut_write_k_i,
    input wire [15:0] lut_write_b_i,
    input wire [49:0] lut_write_log_i,
	input logic clk_i,
	input logic rst_ni,
    input lpu_dma_abi_pkg::lite_in_t miu_ctrl_i, output lpu_dma_abi_pkg::lite_out_t miu_ctrl_o,
    // Four read-only instruction links and sixteen full duplex data links.
    input wire [3:0] i_arready_i,i_rvalid_i,input lpu_dma_abi_pkg::r_t i_r_i[4],
    output wire [3:0] i_arvalid_o,i_rready_o,output lpu_dma_abi_pkg::ax_t i_ar_o[4],
    input lpu_dma_abi_pkg::mc_in_t d_axi_i[16],output lpu_dma_abi_pkg::mc_out_t d_axi_o[16],
    output wire [19:0] miu_isolated_o,output wire [63:0] miu_events_o,output wire miu_irq_o,
    // Ordered descriptor TCM interfaces: I, D, P. No payload may use TCM.
    output wire [2:0] tcm_req_o,tcm_rready_o,output lpu_dma_abi_pkg::rd_req_t tcm_addr_o[3],
    input wire [2:0] tcm_ready_i,tcm_rvalid_i,input lpu_dma_abi_pkg::rd_rsp_t tcm_rsp_i[3],
    // Direct Push: I, East D, West D, East P, West P.
    input wire [4:0] push_valid_i,input wire [4:0][2:0] push_lane_i,
    input wire [4:0][255:0] push_data_i,output wire [4:0] push_ready_o,
    input lpu_dma_topology_pkg::window_t window_i[2],input wire [1:0] window_valid_i,
    output wire [1:0] window_ready_o,native_idle_o,native_fault_o,
    output wire [1:0][39:0] released_o,
    input wire phase_start_i,input wire [63:0] generation_i,input wire [31:0] phase_i,
    output wire [NI-1:0] miu_icmd_o,miu_iwrite_o,miu_ifail_o,
    output lpu_dma_abi_pkg::i_desc_t miu_imeta_o[NI],
    output wire [NI-1:0][16:0] miu_iaddr_o,output wire [NI-1:0][1:0] miu_icount_o,
    output wire [NI-1:0][255:0] miu_iwords_o,
    output wire [1:0] page_free_o,
    output wire [3:0] peer_busy_o,
    input wire [3:0] peer_link_drained_i,peer_rx_valid_i,peer_tx_ready_i,
    input wire [3:0][DMA_VECTOR_BYTES*8-1:0] peer_rx_data_i,
    output wire [3:0] peer_rx_ready_o,peer_rx_credit_o,peer_tx_valid_o,
    output wire [3:0][DMA_VECTOR_BYTES*8-1:0] peer_tx_data_o,
    output logic program_running_o,
    output logic qctl_partition_ready_o,qctl_load_ready_o,qctl_receipt_valid_o,
	output logic [31:0] qctl_receipt_tag_o,
	output logic [64-1:0] qctl_receipt_generation_o,
	output logic [63:0] qctl_receipt_cycle_o,
	input logic [QCTL_QUEUE_COUNT-1:0] qctl_sync_valid_i,
	output logic [QCTL_QUEUE_COUNT-1:0] qctl_sync_ready_o,
	output logic [QCTL_QUEUE_COUNT-1:0] qctl_notify_valid_o,
	input logic [QCTL_QUEUE_COUNT-1:0] qctl_notify_ready_i,
	output logic [QCTL_QUEUE_COUNT-1:0] qctl_mem_packet_valid_o,
	output logic [QCTL_QUEUE_COUNT*32-1:0] qctl_mem_packet_ordinal_o,
	input logic [QCTL_QUEUE_COUNT-1:0] qctl_mem_packet_retired_i,
	output logic [QCTL_QUEUE_COUNT-1:0] qctl_queue_active_o,
	output logic [QCTL_QUEUE_COUNT-1:0] qctl_wait_event_blocked_o,
	output logic [QCTL_QUEUE_COUNT*32-1:0] qctl_wait_event_tag_o,
	output logic [QCTL_QUEUE_COUNT-1:0] qctl_primed_o,
	output logic [QCTL_QUEUE_COUNT-1:0] qctl_done_o,
	output logic qctl_fault_o,
	output logic [7:0] qctl_fault_code_o,
    output wire [7:0] qctl_fault_qid_o,

	input logic [2*T*32-1:0] mem_east_edge_valid_i,
	input logic [2*T*32*64-1:0] mem_east_edge_data_i,
	output logic [2*T*32-1:0] mem_east_edge_valid_o,
	output logic [2*T*32*64-1:0] mem_east_edge_data_o,
	input logic [2*T*32-1:0] mem_west_edge_valid_i,
	input logic [2*T*32*64-1:0] mem_west_edge_data_i,
	output logic [2*T*32-1:0] mem_west_edge_valid_o,
	output logic [2*T*32*64-1:0] mem_west_edge_data_o,
	output logic [lpu_pkg::MEM_BANK_COUNT-1:0] mem_fault_o,
	output logic [1:0] mxm_fault_o,
	output logic [1:0] sxm_fault_o,
	output logic vxm_fault_o,
    output logic [1:0] stream_conflict_o
);

	if (PRODUCT_PROFILE && (!(T==2 || T==4) || !ENABLE_QCTL || !ENABLE_STATIC_WEIGHTS ||
	    !ENABLE_SXM_VXM_EXECUTION || MEM_DEPTH_ROWS!=0 ||
	    ACTIVE_MEM_COLUMNS!=lpu_pkg::mem_slices_per_side_for_tiles(T) ||
	    MXM_ACCUMULATOR_BLOCK_COUNT!=lpu_pkg::MXM_ACCUMULATOR_BLOCK_COUNT ||
        PROGRAM_ACTIVE_CONTEXTS!=4 ||
	    PROGRAM_MEM_IMEM_DEPTH!=lpu_pkg::dma_mixed_mem_imem_depth(DMA_VECTOR_BYTES) ||
	    PROGRAM_MXM_IMEM_DEPTH!=lpu_pkg::dma_mixed_mxm_imem_depth(DMA_VECTOR_BYTES) ||
	    PROGRAM_VXM_IMEM_DEPTH!=(T==2 ? 256 : 1536) || PROGRAM_SXM_IMEM_DEPTH!=1024 ||
        DMA_RT!=lpu_pkg::dma_mixed_rt(DMA_VECTOR_BYTES) || DMA_Q!=lpu_pkg::dma_mixed_q(DMA_VECTOR_BYTES)))
	  initial $fatal(1,"Non-product overrides in mixed LPU16/32 product profile");
	logic [lpu_pkg::MEM_BANK_COUNT-1:0] local_mem_issue_valid;
	logic [lpu_pkg::MEM_BANK_COUNT*lpu_pkg::MEM_INSTRUCTION_WIDTH-1:0] local_mem_issue_instruction;
	logic [lpu_pkg::MEM_BANK_COUNT*32-1:0] local_mem_issue_cycle;
	logic [3:0] local_mxm_load_issue_valid;
	logic [4*29-1:0] local_mxm_load_issue_instruction;
	logic [4*32-1:0] local_mxm_load_issue_cycle;
	logic [3:0] local_mxm_dequant_issue_valid;
	logic [4*16-1:0] local_mxm_dequant_issue_instruction;
	logic [4*32-1:0] local_mxm_dequant_issue_cycle;
	logic [3:0] local_mxm_compute_issue_valid;
	logic [4*49-1:0] local_mxm_compute_issue_instruction;
	logic [4*32-1:0] local_mxm_compute_issue_cycle;

    localparam W=T*64,BG_BANKS=4*ACTIVE_MEM_COLUMNS;
    import lpu_dma_topology_pkg::*;
    wire fabric_ready;
    localparam integer NATIVE_MEM_ROWS = MEM_DEPTH_ROWS==0 ? lpu_pkg::bank_rows_for_tiles(T) : MEM_DEPTH_ROWS;
    wire [23:0] pending,fetched,desc_valid,desc_bad,take,completed,failed,reserve,push_room;
    wire [23:0][63:0] desc_addr;
    wire [23:0][7:0] complete_id,dep,signal_num;
    wire [23:0] allow,reject,dep_allow,qcredit,qreserve;
    wire [3:0] peer_start;
    wire [1:0] phase_ready,page_credit;
    wire page_watch,qroute_idle;
    assign allow=dep_allow&qcredit;
    assign qreserve={peer_start,take[19:0]}&~desc_bad;
    wire [63:0] offered;
    wire dep_fault;
    wire [23:0] complete_valid,complete_failed;
    wire [3:0][255:0] di,dp;
    wire [15:0][511:0] dd;
    wire [2:0] tcm_fault;
    wire [19:0] rd_fire,wr_fire;
    wire [15:0] dvalid,dbusy;
    wire [BG_BANKS-1:0] protect,readable;
    wire [3:0][BG_BANKS-1:0] pclaim;
    wire [BG_BANKS-1:0] external_claim=pclaim[0]|pclaim[1]|pclaim[2]|pclaim[3];
    wire [BG_BANKS-1:0] reader_mask,reader_enter,compute_tail;
    logic [BG_BANKS-1:0] peer_tail;
    wire [BG_BANKS-1:0] inflight=peer_tail|compute_tail;
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)peer_tail<=0;else peer_tail<=external_claim;
    lpu_dma_abi_pkg::d_desc_t ddesc[16];
    native_req_t ld[16],st[16];
    native_rsp_t ld_rsp[16],st_rsp[16];
    native_req_t [19:0] native_req[2];
    native_rsp_t [19:0] native_rsp[2];
    wire wx,wwbad,wrbad;
    wire [15:0] wwa,wra;
    wire [31:0] wwd,wrd;
    wire [3:0] i_isolated;
    logic [3:0] wrong_id;
    wire [3:0][7:0] i_retire_id;
    wire [3:0] qwrite,qready,qlast,qerr;
    wire [3:0][7:0] qid;
    wire [3:0][8:0] qaddr;
    wire [3:0][95:0] qdata;
    lpu_program_load_pkg::ack_t [NI-1:0][8:0] i_ack;
    logic [63:0] events_set;
    lpu_dma_abi_pkg::qout_t mq;lpu_dma_abi_pkg::qin_t qfb;
    import lpu_program_load_pkg::*;
    localparam int IL=NI/2;
    wire [NI-1:0] cmd_valid,cmd_bad,consume,i_completed,i_failed,i_av,i_ar,i_rv,i_rr;
    lpu_dma_abi_pkg::rd_req_t i_a[NI];lpu_dma_abi_pkg::rd_rsp_t i_r[NI];
    wire [NI-1:0][63:0] i_signals;
    wire [NI-1:0] rec_valid,rec_ready,chain_idle,route_fault,outer_valid,outer_ready;
    wire [IL-1:0] vx_valid,vx_ready;
    record_t [NI-1:0] records,outer;record_t [IL-1:0] vx;record_t [7*NI-1:0] region;
    wire [207:0] bank_valid,bank_ready;
    wire prog_start,prog_reset,rings_idle,load_complete,prog_quiet,i_wait,start_ready,exec_ready,exec_idle,drained,started,ctrl_fault;
    wire [31:0] i_pending_bytes,schedule_cycle;
    logic prog_done;fault_t first_fault,sink_fault,half_detail[2];wire [7:0] vx_bad;
    // Execution failures may be shared by several queues. Never invent a
    // descriptor identity for such a fault. The per-FU outputs give the detail.
    wire runtime_error=(|mem_fault_o)||(|mxm_fault_o)||(|sxm_fault_o)||vxm_fault_o||
                       (|stream_conflict_o)||qctl_fault_o;
    always_comb begin
      sink_fault=half_detail[1];if(half_detail[0].valid)sink_fault=half_detail[0];
      for(int q=7;q>=0;q--)if(vx_bad[q])sink_fault='{1'b1,PROGRAM_TARGET_VXM,8'(q),PROGRAM_FAULT_COMMIT};
      if(!sink_fault.valid && started && !prog_done && runtime_error)
        sink_fault='{1'b1,PROGRAM_TARGET_RESERVED,8'hff,PROGRAM_FAULT_EXECUTION};
    end
    // A manually run or previously consumed epoch cannot restart at cycle 0.
    logic qctl_epoch_used;
    lpu_dma_abi_pkg::qout_t qcfg;
    always_comb begin
      qcfg=mq;
      qcfg.run=program_running_o||mq.run;
    end
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)qctl_epoch_used<=0;
      else if(mq.clear_epoch)qctl_epoch_used<=0;
      else if(qcfg.run&&(|qctl_queue_active_o))qctl_epoch_used<=1;
    wire qctl_start_safe=!ENABLE_QCTL||(!(mq.run||mq.load_mode||mq.clear_epoch||mq.pv||mq.lv)&&!qctl_epoch_used);
    assign start_ready=!dep_fault&&load_complete&&exec_ready&&qctl_start_safe&&!(|native_fault_o)&&!(|miu_isolated_o[3:0])&&!(|tcm_fault);
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)prog_done<=0;else if(prog_reset)prog_done<=0;
      else if(program_running_o&&exec_idle&&drained&&!ctrl_fault&&!runtime_error)prog_done<=1;
    lpu_program_load_system #(.M(M),.ENABLE_QCTL(ENABLE_QCTL),.F(ACTIVE_MEM_COLUMNS),.MXMS(PROGRAM_MXMS_PER_HEMISPHERE),
      .VECTOR(ENABLE_SXM_VXM_EXECUTION),.MEM_DEPTH(PROGRAM_MEM_IMEM_DEPTH),.MXM_DEPTH(PROGRAM_MXM_IMEM_DEPTH),
      .SXM_DEPTH(PROGRAM_SXM_IMEM_DEPTH),.VXM_DEPTH(PROGRAM_VXM_IMEM_DEPTH)) u_program_load(
      .clk_i,.rst_ni,.clear_i(prog_reset),.cmd_valid,.cmd_bad(cmd_bad|wrong_id),.cmd(miu_imeta_o),.consume,.ack_i(i_ack),.retire_id(i_retire_id),.isolated_o(i_isolated),.completed(i_completed),.failed(i_failed),
      .events(miu_events_o|offered),.signal_evt(i_signals),.av(i_av),.ar(i_ar),.a(i_a),.rv(i_rv),.rr(i_rr),.r(i_r),
      .valid_o(rec_valid),.ready_i(rec_ready),.rec_o(records),.sink_fault,.chain_idle,.route_fault,.rings_idle,
      .i_pending_bytes_o(i_pending_bytes),.i_wait_o(i_wait),.program_load_complete_o(load_complete),
      .quiescent_o(prog_quiet),.first_fault_o(first_fault));
    lpu_program_distribute_system #(.M(M),.F(ACTIVE_MEM_COLUMNS),.MXMS(PROGRAM_MXMS_PER_HEMISPHERE),.VECTOR(ENABLE_SXM_VXM_EXECUTION))
      u_program_distribute(.clk_i,.rst_ni,.clear_i(prog_reset),.valid_i(rec_valid),.ready_o(rec_ready),.rec_i(records),
      .bank_valid_o(bank_valid),.bank_ready_i(bank_ready),.region_o(region),.outer_valid_o(outer_valid),.outer_ready_i(outer_ready),
      .outer_o(outer),.vx_valid_o(vx_valid),.vx_ready_i(vx_ready),.vx_o(vx),.idle_o(chain_idle),.ack_o(i_ack),.qwrite,.qready,.qid,.qaddr,.qdata,.qlast,.qerr,.fault_o(route_fault));
    // Debug taps observe accepted records, never drive the program path.
    assign miu_icmd_o=consume;assign miu_ifail_o=i_failed;
    for(genvar l=0;l<NI;l++)begin
      assign miu_iwrite_o[l]=rec_valid[l]&&rec_ready[l]&&!records[l].prime;
      assign miu_iwords_o[l]={128'b0,records[l].data};assign miu_iaddr_o[l]=records[l].addr;
      assign miu_icount_o[l]=2'(miu_iwrite_o[l]);
    end
    lpu_dma_control_csr #(.ARM(ENABLE_SOC_ARM_CTRL),.ENABLE_I_REARM_PUSH(ENABLE_I_REARM_PUSH)) u_ctrl(
      .clk_i,.rst_ni,.awvalid(miu_ctrl_i.av),.wvalid(miu_ctrl_i.wv),.bready(miu_ctrl_i.br),
      .arvalid(miu_ctrl_i.rv),.rready(miu_ctrl_i.rr),.awaddr(miu_ctrl_i.wa),.araddr(miu_ctrl_i.ra),
      .wdata(miu_ctrl_i.data),.wstrb(miu_ctrl_i.strb),.awready(miu_ctrl_o.ar),.wready(miu_ctrl_o.wr),
      .bvalid(miu_ctrl_o.bv),.arready(miu_ctrl_o.rar),.rvalid(miu_ctrl_o.rv),
      .bresp(miu_ctrl_o.b),.rresp(miu_ctrl_o.r),.rdata(miu_ctrl_o.data),
      .take(qreserve),.dep,.signal_num,.retire_id(complete_id),
      .page_free(page_free_o),.page_credit,.page_watch,.allow(dep_allow),.reject,.offered,.dep_fault,
      .isolated(miu_isolated_o),.rd_fire,.wr_fire,.reserve,.push_room,.pending,.desc_addr,.fetched,.completed,.failed,
      .tcm_fault,.native_fault(native_fault_o),.wx,.wwa,.wra,.wwd,.wwbad,.wrbad,.wrd,
      .first_fault,.start_ready,.prog_running(program_running_o),.prog_done,.prog_quiet,
      .prog_start,.prog_reset,.rings_idle,.irq(miu_irq_o),.q_enabled(ENABLE_QCTL),.qfb,.qctl(mq),
      .events_set,.events(miu_events_o));
    for(genvar j=0;j<3;j++)begin:g_tcm
      localparam int B=j==0?0:j==1?4:20,N=j==1?16:4,A=j==0?0:j==1?1:3,K=j==0?1:2,L=j==1?2:1;
      wire [N-1:0][L*256-1:0] words;
      if(j==0)assign di=words;
      if(j==1)assign dd=words;
      if(j==2)assign dp=words;
      lpu_dma_descriptor_ingress #(.N(N),.BEATS(L),.PORTS(K)) u_fetch(
        .clk_i,.rst_ni,.push_valid(push_valid_i[A+:K]),.push_ready(push_ready_o[A+:K]),
        .push_lane(push_lane_i[A+:K]),.push_data(push_data_i[A+:K]),
        .reserve(reserve[B+:N]),.push_room(push_room[B+:N]),.isolated(tcm_fault[j]),
        .pending(pending[B+:N]),.addr(desc_addr[B+:N]),.fetched(fetched[B+:N]),
        .valid(desc_valid[B+:N]),.bad(desc_bad[B+:N]),.descriptor(words),.consume(take[B+:N]),
        .req_valid(tcm_req_o[j]),.req_ready(tcm_ready_i[j]),.req(tcm_addr_o[j]),
        .rsp_valid(tcm_rvalid_i[j]),.rsp_ready(tcm_rready_o[j]),.rsp(tcm_rsp_i[j]));
    end
    assign cmd_valid=desc_valid[3:0]&(allow[3:0]|desc_bad[3:0]);assign cmd_bad=desc_bad[3:0]|reject[3:0];assign take[3:0]=consume;
    assign completed[3:0]=i_completed;assign failed[3:0]=i_failed;assign complete_id[3:0]=i_retire_id;
    assign miu_isolated_o[3:0]=i_isolated|wrong_id;
    assign wr_fire[3:0]=0;
    for(genvar i=0;i<4;i++)begin:g_instruction
      assign miu_imeta_o[i]=lpu_dma_abi_pkg::i_desc_t'(di[i]);
      // A poisoned segment cannot produce the event a later command awaits.
      // Drain that command as a failed CQ entry without taking a dependency
      // token. Keep output credit checks and preserve its original signal ID.
      assign dep[i]=(first_fault.valid || miu_isolated_o[i]) ? 8'd0 : miu_imeta_o[i].dep_id;
      assign signal_num[i]=miu_imeta_o[i].signal_id;
      assign i_arvalid_o[i]=i_av[i];
      assign i_ar[i]=i_arready_i[i];
      assign i_ar_o[i]='{i_a[i].addr,8'd0,i_a[i].len,3'd5,2'b01};
      assign i_rv[i]=i_rvalid_i[i];assign i_rready_o[i]=i_rr[i];
      assign rd_fire[i]=i_rv[i]&&i_rr[i];
      assign i_r[i]='{i_r_i[i].data,i_r_i[i].id!=0?2'b10:i_r_i[i].resp,i_r_i[i].last};
      always_ff @(posedge clk_i or negedge rst_ni)
        if(!rst_ni)wrong_id[i]<=0;
        else if(i_rvalid_i[i]&&i_r_i[i].id!=0)wrong_id[i]<=1;
    end
    for(genvar j=0;j<16;j++)begin:g_data
      localparam int H=j/8,L=j%8;
      assign ddesc[j]=lpu_dma_abi_pkg::d_desc_t'(dd[j]);
      assign dep[4+j]=ddesc[j].dep_id;assign signal_num[4+j]=ddesc[j].signal_id;
      assign dvalid[j]=desc_valid[j+4]&&(desc_bad[j+4]||allow[j+4]);
      assign native_req[H][L]=ld[j];assign native_req[H][10+L]=st[j];
      assign ld_rsp[j]=native_rsp[H][L];assign st_rsp[j]=native_rsp[H][10+L];
      assign rd_fire[j+4]=d_axi_i[j].rvalid&&d_axi_o[j].rready;
      assign wr_fire[j+4]=d_axi_i[j].wready&&d_axi_o[j].wvalid;
    end
    lpu_dma_data_ports #(.T(T),.F(ACTIVE_MEM_COLUMNS),.ROWS(NATIVE_MEM_ROWS),.ARM(ENABLE_SOC_ARM_CTRL)) u_data(
      .clk_i,.rst_ni,.valid(dvalid),.bad(desc_bad[19:4]|reject[19:4]),.desc(ddesc),.take(take[19:4]),
      .completed(completed[19:4]),.failed(failed[19:4]),.isolated(miu_isolated_o[19:4]),.busy(dbusy),
      .signal_id(complete_id[19:4]),.axi_i(d_axi_i),.axi_o(d_axi_o),.ld,.st,.ld_rsp,.st_rsp,
      .enabled(ENABLE_STATIC_WEIGHTS||ENABLE_SOC_ARM_CTRL),.wr(wx),.wa(wwa),.ra(wra),.wd(wwd),
      .wbad(wwbad),.rbad(wrbad),.rd(wrd),.inflight,.external_claim,.protect,.readable,
      .reader_mask(reader_mask|{BG_BANKS{prog_start}}),.reader_enter,
      .reader_fault(runtime_error||ctrl_fault),.page_credit,.page_watch,.page_free(page_free_o));
    for(genvar j=0;j<4;j++)begin:g_peer
      localparam int H=j/2,L=8+j%2;
      wire lpu_dma_abi_pkg::p_desc_t d=lpu_dma_abi_pkg::p_desc_t'(dp[j]);
      assign dep[20+j]=d.dep_id;assign signal_num[20+j]=d.signal_id;
      wire valid=desc_valid[20+j]&&(desc_bad[20+j]||allow[20+j]);
      assign complete_id[20+j]=desc_bad[20+j]?0:d.signal_id;
      assign take[20+j]=completed[20+j];
      lpu_dma_peer_port #(.INDEX(j),.T(T),.F(ACTIVE_MEM_COLUMNS),.ROWS(NATIVE_MEM_ROWS),.ENABLE(ENABLE_PEER)) u_port(
        .clk_i,.rst_ni,.valid,.bad(desc_bad[20+j]||reject[20+j]),.desc(d),.protect,.readable,.claim(pclaim[j]),
        .start_o(peer_start[j]),.done(completed[20+j]),.failed(failed[20+j]),.busy(peer_busy_o[j]),
        .link_drained(peer_link_drained_i[j]),.rx_valid(peer_rx_valid_i[j]),.tx_ready(peer_tx_ready_i[j]),
        .rx_data(peer_rx_data_i[j]),.rx_ready(peer_rx_ready_o[j]),.rx_credit(peer_rx_credit_o[j]),
        .tx_valid(peer_tx_valid_o[j]),.tx_data(peer_tx_data_o[j]),
        .ld(native_req[H][L]),.st(native_req[H][10+L]),.ld_rsp(native_rsp[H][L]),.st_rsp(native_rsp[H][10+L]));
    end
    assign complete_failed=failed&completed;
    for(genvar j=0;j<24;j++)
      assign complete_valid[j]=completed[j]&&complete_id[j][7:6]==2'b10;
    always_comb begin
      events_set=0;
      for(int i=0;i<4;i++)events_set|=i_signals[i];
      for(int i=4;i<24;i++)if(complete_valid[i]&&!failed[i])events_set[complete_id[i][5:0]]=1;
    end

    // Global units are singletons. H=0 is east; H=1 is west.
    wire [1:0] half_ready,half_idle,half_busy,half_frontend_fault,half_conflict;
    wire [2*T*32-1:0] mem_to_vxm_west_valid, vxm_to_mem_east_valid;
    wire [2*T*32*64-1:0] mem_to_vxm_west_data, vxm_to_mem_east_data;
    wire vxm_busy, vxm_stream_conflict, raw_ready, raw_idle, raw_fault, raw_sink_ready;
    wire qctl_all_primed, qctl_all_done;
    lpu_qctl_pkg::control_t qctrl;
    lpu_qctl_pkg::load_t qload;
    lpu_qctl_pkg::feedback_t qstatus[2];
    wire [3:0] qwrote;
    wire [227:0] qctl_fire;
    wire [7:0] qctl_error_qid;
    assign qctl_fault_qid_o=qctl_error_qid;
    initial if(QCTL_QUEUE_COUNT!=228)$fatal(1,"Distributed profile requires 228 logical QIDs");
    assign stream_conflict_o=half_conflict | {2{vxm_stream_conflict}};

    lpu_execution_control #(.ENABLE_QCTL(ENABLE_QCTL)) execution(
      .clk_i,.rst_ni,.program_reset_i(prog_reset),.segment_retired_i(prog_done||ctrl_fault),.program_start_i(prog_start&&load_complete),
      .half_ready,.half_idle,.half_busy,.half_frontend_fault,.half_route_error('0),.half_relay_fault({2{|route_fault}}),
      .half_mem_program_error({2{first_fault.valid}}),.commit_valid_q('0),
      .external_edge_valid((|mem_east_edge_valid_o)||(|mem_west_edge_valid_o)||(|vxm_to_mem_east_valid)),
      .raw_ready,.raw_idle,.raw_fault(raw_fault||vxm_fault_o),.vxm_busy,.compat_ready(1'b1),.compat_idle(1'b1),
      .compat_fault(1'b0),.qctl_all_primed(qctl_all_primed||!(|qctl_queue_active_o)),.qctl_all_done(qctl_all_done||!(|qctl_queue_active_o)),.qctl_fault_o,.program_start_ready_o(exec_ready),
      .all_frontends_ready_o(),.all_frontends_idle_o(exec_idle),.execution_drained_o(drained),.started_o(started),
      .execution_run(program_running_o),.datapath_enabled_q(),.frontend_fault_o(ctrl_fault),.frontend_fault_code_o(),.schedule_cycle_o(schedule_cycle));
    for(genvar h=0;h<2;h++) begin : gen_hemisphere
        wire [113:0] sync_i,notify_ready,retired,active,primed,done,waiting,sync_ready,notify_v,packet,fire;
        wire [113:0][31:0] wait_tag,ordinal;
        for(genvar a=0;a<114;a++)begin:g_qctl_numbering
            localparam int Q=a<104?h*104+a:208+((a-104)/2)*4+h*2+a%2;
            assign {sync_i[a],notify_ready[a],retired[a]}=
              {qctl_sync_valid_i[Q],qctl_notify_ready_i[Q],qctl_mem_packet_retired_i[Q]};
            assign {qctl_queue_active_o[Q],qctl_primed_o[Q],qctl_done_o[Q],qctl_wait_event_blocked_o[Q],
                    qctl_sync_ready_o[Q],qctl_notify_valid_o[Q],qctl_mem_packet_valid_o[Q],qctl_fire[Q]}=
              {active[a],primed[a],done[a],waiting[a],sync_ready[a],notify_v[a]&&!qctrl.barrier,packet[a],fire[a]};
            assign qctl_wait_event_tag_o[Q*32+:32]=wait_tag[a];
            assign qctl_mem_packet_ordinal_o[Q*32+:32]=ordinal[a];
        end
        lpu_hemisphere #(.M(M),.H(h), .DMA_TILES(T), .PACKED_MEM_ROW_BITS(PACKED_MEM_ROW_BITS),
            .MEM_IMEM_DEPTH(PROGRAM_MEM_IMEM_DEPTH),.MXM_IMEM_DEPTH(PROGRAM_MXM_IMEM_DEPTH),
            .SXM_IMEM_DEPTH(PROGRAM_SXM_IMEM_DEPTH),.MEM_DEPTH_ROWS(NATIVE_MEM_ROWS),
            .ACTIVE_CONTEXTS(PROGRAM_ACTIVE_CONTEXTS),.ACTIVE_MEM_COLUMNS(ACTIVE_MEM_COLUMNS),
            .MXM_ACCUMULATOR_BLOCK_COUNT(MXM_ACCUMULATOR_BLOCK_COUNT),.ENABLE_SXM_VXM_EXECUTION(ENABLE_SXM_VXM_EXECUTION),
            .QCTL_QUEUE_COUNT(QCTL_QUEUE_COUNT),.ENABLE_QCTL(ENABLE_QCTL)) u_half (
            .clk_i,
            .rst_ni,
            .program_reset_i(prog_reset),.run_i(program_running_o),.cycle_i(schedule_cycle),
            .bank_valid_i(bank_valid[h*104+:104]),.bank_ready_o(bank_ready[h*104+:104]),.region_i(region[h*IL*7+:IL*7]),
            .detail_o(half_detail[h]),.outer_i(outer[h*IL+:IL]),.outer_valid_i(outer_valid[h*IL+:IL]),.outer_ready_o(outer_ready[h*IL+:IL]),
            .req_i(native_req[h]),.rsp_o(native_rsp[h]),.window_i(window_i[h]),
            .window_valid_i(window_valid_i[h]),.window_ready_o(window_ready_o[h]),
            .page_owned_i(protect[h*2*ACTIVE_MEM_COLUMNS+:2*ACTIVE_MEM_COLUMNS]),
            .page_readable_i(readable[h*2*ACTIVE_MEM_COLUMNS+:2*ACTIVE_MEM_COLUMNS]),
            .reader_mask_o(reader_mask[h*2*ACTIVE_MEM_COLUMNS+:2*ACTIVE_MEM_COLUMNS]),
            .reader_enter_o(reader_enter[h*2*ACTIVE_MEM_COLUMNS+:2*ACTIVE_MEM_COLUMNS]),
            .compute_tail_o(compute_tail[h*2*ACTIVE_MEM_COLUMNS+:2*ACTIVE_MEM_COLUMNS]),
            .phase_ready_o(phase_ready[h]),.phase_permit_i(&phase_ready),.phase_start_i,.generation_i,.phase_i,.native_idle_o(native_idle_o[h]),
            .native_fault_o(native_fault_o[h]),.released_o(released_o[h]),
            .cfg(qcfg),.ctl(qctrl),.load(qload),.sync_i,.notify_ready,.retired,
            .active,.primed,.done,.waiting,.sync_ready,.notify_v,.packet,.fire,.wait_tag,.ordinal,
            .qwrite(qwrite[h*2+:2]),.qlast(qlast[h*2+:2]),.qid(qid[h*2+:2]),.qaddr(qaddr[h*2+:2]),
            .qdata(qdata[h*2+:2]),.wrote(qwrote[h*2+:2]),.fb(qstatus[h]),
            .half_ready_o(half_ready[h]),
            .half_idle_o(half_idle[h]),
            .half_busy_o(half_busy[h]),
            .half_frontend_fault_o(half_frontend_fault[h]),
            .local_mem_issue_valid_o(local_mem_issue_valid[h*(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)+:(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)]),
            .local_mem_issue_instruction_o(local_mem_issue_instruction[h*(lpu_pkg::MEM_BANKS_PER_HEMISPHERE*lpu_pkg::MEM_INSTRUCTION_WIDTH)+:(lpu_pkg::MEM_BANKS_PER_HEMISPHERE*lpu_pkg::MEM_INSTRUCTION_WIDTH)]),
            .local_mem_issue_cycle_o(local_mem_issue_cycle[h*(lpu_pkg::MEM_BANKS_PER_HEMISPHERE*32)+:(lpu_pkg::MEM_BANKS_PER_HEMISPHERE*32)]),
            .local_mxm_load_issue_valid_o(local_mxm_load_issue_valid[h*2+:2]),
            .local_mxm_load_issue_instruction_o(local_mxm_load_issue_instruction[h*58+:58]),
            .local_mxm_load_issue_cycle_o(local_mxm_load_issue_cycle[h*64+:64]),
            .local_mxm_dequant_issue_valid_o(local_mxm_dequant_issue_valid[h*2+:2]),
            .local_mxm_dequant_issue_instruction_o(local_mxm_dequant_issue_instruction[h*32+:32]),
            .local_mxm_dequant_issue_cycle_o(local_mxm_dequant_issue_cycle[h*64+:64]),
            .local_mxm_compute_issue_valid_o(local_mxm_compute_issue_valid[h*2+:2]),
            .local_mxm_compute_issue_instruction_o(local_mxm_compute_issue_instruction[h*98+:98]),
            .local_mxm_compute_issue_cycle_o(local_mxm_compute_issue_cycle[h*64+:64]),
            .mem_east_edge_valid_o(mem_east_edge_valid_o[h*(T*32)+:(T*32)]),
            .mem_east_edge_data_o(mem_east_edge_data_o[h*(T*32*64)+:(T*32*64)]),
            .mem_west_edge_valid_i(mem_west_edge_valid_i[h*(T*32)+:(T*32)]),
            .mem_west_edge_data_i(mem_west_edge_data_i[h*(T*32*64)+:(T*32*64)]),
            .mem_west_edge_valid_o(mem_west_edge_valid_o[h*(T*32)+:(T*32)]),
            .mem_west_edge_data_o(mem_west_edge_data_o[h*(T*32*64)+:(T*32*64)]),
            .vxm_to_mem_east_valid(vxm_to_mem_east_valid[h*(T*32)+:(T*32)]),
            .vxm_to_mem_east_data(vxm_to_mem_east_data[h*(T*32*64)+:(T*32*64)]),
            .mem_to_vxm_west_valid(mem_to_vxm_west_valid[h*(T*32)+:(T*32)]),
            .mem_to_vxm_west_data(mem_to_vxm_west_data[h*(T*32*64)+:(T*32*64)]),
            .mem_fault_o(mem_fault_o[h*(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)+:(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)]),
            .sxm_fault_o(sxm_fault_o[h]),
            .mxm_fault_o(mxm_fault_o[h]),
            .local_conflict_o(half_conflict[h])
        );
    end

        assign qfb='{route_idle:qroute_idle,active:228'(qctl_queue_active_o),er:fabric_ready,pr:qctl_partition_ready_o,lr:qctl_load_ready_o,
          receipt:qctl_receipt_valid_o,primed:qctl_all_primed,done:qctl_all_done,fault:qctl_fault_o,
          tag:qctl_receipt_tag_o,generation:qctl_receipt_generation_o,edge_stamp:qctl_receipt_cycle_o};
        // The four control writers have disjoint queue ownership. A rejected
        // write returns an error, never a fabricated commit.
        assign qready={4{rst_ni}};
        assign qerr=qwrite&~qwrote;
        if(ENABLE_QCTL)begin : gen_qctl
            lpu_qctl_routes #(.BANKS(2*ACTIVE_MEM_COLUMNS),.MXMS(PROGRAM_MXMS_PER_HEMISPHERE)) coordinator(
              .clk_i,.rst_ni,.cfg(qcfg),.active(qctl_queue_active_o),.phase_mode(1'b1),.receipt_ready(mq.receipt_ready),
              .reserve_valid(qreserve),.reserve_id(signal_num),.credit_ready(qcredit),.route_idle(qroute_idle),
              .complete_valid,.complete_failed,.complete_id,.fb(qstatus),.ctl(qctrl),.load(qload),
              .partition_ready(qctl_partition_ready_o),.load_ready(qctl_load_ready_o),.event_ready(fabric_ready),
              .receipt_valid(qctl_receipt_valid_o),.receipt_generation(qctl_receipt_generation_o),
              .receipt_cycle(qctl_receipt_cycle_o),.receipt_tag(qctl_receipt_tag_o),
              .primed(qctl_all_primed),.done(qctl_all_done),.fault(qctl_fault_o),.fault_code(qctl_fault_code_o),
              .fault_qid(qctl_error_qid));
        end else begin : gen_no_qctl
            assign qcredit='1;assign qroute_idle=1;
            assign {qctrl,qload,qctl_partition_ready_o,qctl_load_ready_o,fabric_ready,qctl_receipt_valid_o,
              qctl_receipt_tag_o,qctl_receipt_generation_o,qctl_receipt_cycle_o,qctl_fault_o,
              qctl_fault_code_o,qctl_error_qid}='0;
            assign {qctl_all_primed,qctl_all_done}='1;
        end

    generate if (ENABLE_SXM_VXM_EXECUTION) begin : gen_vxm_execution
    wire [IL-1:0] prime,last;wire [IL-1:0][12:0] dest;wire [IL-1:0][16:0] addr;
    wire [IL-1:0][127:0] data;wire [IL-1:0][3:0] strb;
    for(genvar l=0;l<IL;l++)assign {prime[l],dest[l],addr[l],strb[l],last[l],data[l]}=vx[l];
    lpu_vxm_subsystem #(.IL(IL),.TILES(T),.IMEM_DEPTH(PROGRAM_VXM_IMEM_DEPTH)) u_vxm_subsystem (
        .clk_i,.rst_ni,.program_reset_i(prog_reset),.frontend_clear_i(1'b0),.clear_queue_i('0),.run_i(program_running_o),.schedule_cycle_i(schedule_cycle),
        .lut_config_valid_i,.lut_config_bank_i,.lut_config_input_min_i,.lut_config_segment_width_i,.lut_write_valid_i,.lut_write_bank_i,.lut_write_address_i,.lut_write_k_i,.lut_write_b_i,.lut_write_log_i,
        .program_valid_i(vx_valid),.program_ready_o(vx_ready),.program_control_i(prime),
        .program_destination_i(dest),.program_address_i(addr),.program_data_i(data),.program_strb_i(strb),.program_last_i(last),
        .program_error_o(raw_fault),.queue_fault_o(vx_bad),.frontend_ready_o(raw_ready),.frontend_idle_o(raw_idle),.done_o(),.busy_o(vxm_busy),
        .west_from_mem_valid_i(mem_to_vxm_west_valid),
        .west_from_mem_data_i(mem_to_vxm_west_data),
        .external_east_valid_i(mem_east_edge_valid_i),
        .external_east_data_i(mem_east_edge_data_i),
        .east_to_mem_valid_o(vxm_to_mem_east_valid),
        .east_to_mem_data_o(vxm_to_mem_east_data),
        .fault_o(vxm_fault_o),
        .conflict_o(vxm_stream_conflict)
    );
    end else begin : gen_vxm_passive
        assign vx_ready='0;assign vx_bad=0;
        assign vxm_busy=0;assign raw_sink_ready=0;assign raw_fault=0;assign raw_ready=1;assign raw_idle=1;
        // MEM/MXM-only build: keep the real VXM boundary routing, with
        // no VXM consumer/producer. No issue queue or ALUs are synthesized.
        lpu_vxm_stream_bridge #(.TILES(T)) u_stream_bridge (
            .west_from_mem_valid_i(mem_to_vxm_west_valid),
            .west_from_mem_data_i(mem_to_vxm_west_data),
            .external_east_valid_i(mem_east_edge_valid_i),
            .external_east_data_i(mem_east_edge_data_i),
            .west_consumed_i('0), .produced_valid_i('0), .produced_data_i('0),
            .east_to_mem_valid_o(vxm_to_mem_east_valid),
            .east_to_mem_data_o(vxm_to_mem_east_data), .conflict_o(vxm_stream_conflict)
        );
        assign vxm_fault_o = 1'b0;
    end endgenerate

    // synthesis translate_off
`ifndef SYNTHESIS
    // Observation only: the short FFN fixture dedicates group 12 and SR30/31
    // to Peer during RUN. These taps cannot authorize retirement or re-arm.
    // In particular, seeing an idle half once is not a completion token.
    if (T==4 && ACTIVE_MEM_COLUMNS==52 && ENABLE_PEER && ENABLE_SXM_VXM_EXECUTION) begin : g_done_shadow
        wire [1:0] half_clear, half_done, outside_profile, d_pending;
        wire shared_busy = vxm_busy || (|mem_east_edge_valid_o) || (|mem_west_edge_valid_o) ||
                           (|vxm_to_mem_east_valid);
        wire error_seen = ctrl_fault || runtime_error || dep_fault || first_fault.valid ||
                          (|native_fault_o) || (|tcm_fault) || (|miu_isolated_o) || (|failed);
        wire eligible = program_running_o && exec_idle && !shared_busy && !error_seen;
        for (genvar h=0;h<2;h++) begin : side
            wire [19:0] fire = gen_hemisphere[h].u_half.u_mem_subsystem.u_native_transport.launch;
            wire [19:0][35:0] live = gen_hemisphere[h].u_half.u_mem_subsystem.u_native_transport.live;
            wire [103:0] issue = gen_hemisphere[h].u_half.u_mem_subsystem.execution_issue_valid;
            wire [3327:0] inst = gen_hemisphere[h].u_half.u_mem_subsystem.execution_issue_instruction;
            wire [4095:0] sr = gen_hemisphere[h].u_half.u_mem_subsystem.sr_valid;
            wire [12:0] groups = gen_hemisphere[h].u_half.u_mem_subsystem.u_native_mem.mem_group_busy;
            wire [415:0] commits = gen_hemisphere[h].u_half.u_mem_subsystem.normal_write_committed;
            wire [103:0] shared_sr;
            wire [19:0] wrong_bank;
            for (genvar b=0;b<104;b++)
                assign shared_sr[b] = issue[b] && inst[32*b+3+:5]>=30;
            for (genvar l=0;l<20;l++)
                assign wrong_bank[l] = fire[l] && ((native_req[h][l].bank>=96) != (l%10>=8));
            assign outside_profile[h] = (|shared_sr) || (|issue[103:96]) || (|wrong_bank);
            // Include new launches and in-flight KV transfers. This models
            // physical waves, not AXI completion, page release or Peer CQ.
            assign d_pending[h] = (|fire[7:0]) || (|fire[17:10]) || (|live[7:0]) || (|live[17:10]);
            assign half_clear[h] = half_idle[h] && !half_busy[h];
            assign half_done[h] = half_idle[h] && !d_pending[h] &&
                !gen_hemisphere[h].u_half.sxm_busy && !(|gen_hemisphere[h].u_half.mxm_execution_busy) &&
                !gen_hemisphere[h].u_half.edge_execution_busy && !(|gen_hemisphere[h].u_half.launch) &&
                !(|compute_tail[h*104+:104]) && !(|issue) && !(|groups[11:0]) &&
                !(|commits[383:0]) && !(|(sr & {128{32'h3fff_ffff}}));
        end
        logic unsupported_q;
        wire unsupported = (|outside_profile) || (|qctl_queue_active_o) || (|qctl_fire) ||
                           (|mem_east_edge_valid_i) || (|mem_west_edge_valid_i);
        always_ff @(posedge clk_i or negedge rst_ni)
            if (!rst_ni) unsupported_q <= 1'b0;
            else if (prog_reset) unsupported_q <= 1'b0;
            else if (program_running_o && unsupported) unsupported_q <= 1'b1;
        wire split_done = eligible && (&half_clear);
        wire compute_done = eligible && (&half_done) && !unsupported && !unsupported_q;
        wire load_safe = prog_done && prog_quiet && !program_running_o && !error_seen &&
                         !prog_start && !prog_reset && !(|qctl_queue_active_o);
    end
`endif
    // synthesis translate_on
endmodule
