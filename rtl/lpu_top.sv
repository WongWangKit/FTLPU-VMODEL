module lpu_top #(
    parameter int MIU_AXI_PORTS=lpu_miu_cfg_pkg::MIU_AXI_PORTS,
    parameter bit ENABLE_SOC_ARM_CTRL=lpu_miu_cfg_pkg::ENABLE_SOC_ARM_CTRL,
    localparam int M=MIU_AXI_PORTS, NI=lpu_miu_cfg_pkg::ni(M),ND=lpu_miu_cfg_pkg::nd(M), MW=lpu_miu_cfg_pkg::waves(M), NW=2*MW,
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
	parameter bit PRODUCT_PROFILE = 1'b0,
    parameter bit ENABLE_PEER = 1'b0,
	parameter bit ENABLE_QCTL = PRODUCT_PROFILE,
	parameter bit ENABLE_STATIC_WEIGHTS = PRODUCT_PROFILE,
	parameter bit ENABLE_SXM_VXM_EXECUTION = 1'b1,
    parameter integer QCTL_QUEUE_COUNT = 228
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
    input lpu_miu_cfg_pkg::lite_in_t miu_ctrl_i, output lpu_miu_cfg_pkg::lite_out_t miu_ctrl_o,
    input lpu_miu_cfg_pkg::mc_in_t miu_axi_i[M],output lpu_miu_cfg_pkg::mc_out_t miu_axi_o[M],
    output wire [M-1:0] miu_isolated_o, output wire [63:0] miu_events_o,output wire miu_irq_o,
    // Trusted scheduler grants reserve a whole tile wave, not one SR beat.
    input wire [1:0][2*ACTIVE_MEM_COLUMNS-1:0] miu_bank_lease_i,input wire [1:0][31:0] miu_sr_lease_i,
    output wire [NI-1:0] miu_icmd_o,miu_iwrite_o,miu_ifail_o,
    output lpu_miu_cfg_pkg::i_desc_t miu_imeta_o[NI],
    output wire [NI-1:0][16:0] miu_iaddr_o,output wire [NI-1:0][1:0] miu_icount_o,
    output wire [NI-1:0][255:0] miu_iwords_o,
    output wire miu_p_req_o,miu_p_rready_o,output lpu_miu_cfg_pkg::rd_req_t miu_p_addr_o,
    input wire miu_p_ready_i,miu_p_rvalid_i,input lpu_miu_cfg_pkg::rd_rsp_t miu_p_rsp_i,
    output wire [1:0] miu_p_valid_o,output wire [1:0][255:0] miu_p_desc_o,
    output wire peer_busy_o,
    // Fixed peer/bridge confirms no old word, serialization or credit is in flight.
    input tri0 peer_link_drained_i,peer_rx_valid_i,peer_tx_ready_i,input logic [DMA_VECTOR_BYTES*8-1:0] peer_rx_data_i,
    output logic peer_rx_ready_o,peer_rx_credit_o,peer_tx_valid_o,
    output logic [DMA_VECTOR_BYTES*8-1:0] peer_tx_data_o,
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
    wire fabric_ready,peer_req,peer_write,peer_hem;
    wire [6:0] peer_bank;wire [14:0] peer_row;wire [W-1:0] peer_payload;
    wire [4:0] peer_result_sr_o;
    wire pclaim,pissue,psend,phem,pack,ep_ready,ep_result,ep_error;
    wire [6:0] pbank;wire [14:0] prow;wire [4:0] pstream;wire [2:0] plane;
    wire [31:0] pdest=(phem?2*ACTIVE_MEM_COLUMNS:0)+pbank;
    wire [NW-1:0] miu_peer_conflict;
	localparam integer NATIVE_MEM_ROWS = MEM_DEPTH_ROWS==0 ? lpu_pkg::bank_rows_for_tiles(T) : MEM_DEPTH_ROWS;
    wire [NW-1:0] mreq,mwrite,mready,mret,merr,mlease;
    wire [NW-1:0][6:0] mbank;wire [NW-1:0][4:0] mstream;wire [NW-1:0][14:0] mrow;
    wire [NW-1:0][W-1:0] mdin,mdout;
    wire [M-1:0] mav,mrr,mawv,mwv,mbr,marr,mrv,mawr,mwr,mbv;
    lpu_miu_cfg_pkg::ax_t mar[M],maw[M];lpu_miu_cfg_pkg::w_t mw[M];
    lpu_miu_cfg_pkg::r_t mr[M];lpu_miu_cfg_pkg::b_t mb[M];
    wire [NW-1:0] weight_wave;logic [BG_BANKS-1:0] minflight,mforeign,mprotect,mreadable;
    wire [NW-1:0][BG_BANKS-1:0] occupied;
    always_comb begin
      minflight='0;for(int p=0;p<NW;p++)minflight|=occupied[p];
      mforeign='0;if(pack)mforeign[pdest]=1;
    end
    for(genvar p=0;p<NW;p++)begin:g_miu_native
      localparam int H=p/MW;
      wire [31:0] dest=H*2*ACTIVE_MEM_COLUMNS+mbank[p];
      logic [$clog2(18+T)-1:0] outstanding;
      logic [6:0] owned_bank;logic [4:0] owned_stream;
      always_ff @(posedge clk_i or negedge rst_ni)
        if(!rst_ni)begin outstanding<=0;owned_bank<=0;owned_stream<=0;end else begin
          if(mreq[p]&&mready[p])begin owned_bank<=mbank[p];owned_stream<=mstream[p];end
          outstanding<=outstanding+int'(mreq[p]&&mready[p])-int'(mret[p]);
        end
      // A ring mover owns one descriptor (one bank) until all waves retire.
      // Give a simultaneous page reservation priority, but never evict an accepted wave.
      assign occupied[p]=outstanding!=0?(BG_BANKS'(1)<<(H*2*ACTIVE_MEM_COLUMNS+owned_bank)):0;
      assign miu_peer_conflict[p]=outstanding!=0&&phem==H&&(owned_bank==pbank||owned_stream==pstream);
      assign mlease[p]=(mbank[p]<2*ACTIVE_MEM_COLUMNS)&&miu_bank_lease_i[H][mbank[p]]&&miu_sr_lease_i[H][mstream[p]]&&
        !(pclaim&&(pack||!weight_wave[p]||!mprotect[pdest])&&phem==H&&(mbank[p]==pbank||mstream[p]==pstream))&&
        (weight_wave[p]||!mprotect[dest]||(!mwrite[p]&&mreadable[dest]));
    end
    for(genvar p=0;p<M;p++)begin:g_miu_pin
      assign {marr[p],mrv[p],mawr[p],mwr[p],mbv[p],mr[p],mb[p]}=miu_axi_i[p];
      assign miu_axi_o[p]='{mav[p],mrr[p],mawv[p],mwv[p],mbr[p],mar[p],maw[p],mw[p]};
    end
    wire [1:0] dm_ready, dm_err, dm_ret;
    wire [T*64-1:0] dm_data[2];
    wire [1:0] p_retired,p_failed;
    wire ppermit=! (|miu_peer_conflict) && (!mprotect[pdest]||(psend&&mreadable[pdest])) &&
      miu_bank_lease_i[phem][pbank] && miu_sr_lease_i[phem][pstream];
    lpu_miu_peer_ring #(.ENABLE(ENABLE_PEER),.ROWS(NATIVE_MEM_ROWS),.BANKS(2*ACTIVE_MEM_COLUMNS)) p_engine(
      .clk_i,.rst_ni,.valid(miu_p_valid_o),.desc(miu_p_desc_o),.events(miu_events_o),
      .done(p_retired),.failed(p_failed),.claim(pclaim),.issue(pissue),.send(psend),.hem(phem),
      .ack(pack),.accepted(pissue&&ep_ready),.result(ep_result),.error(ep_error),
      .endpoint_busy(peer_busy_o),
      .link_drained(peer_link_drained_i),
      .bank(pbank),.row(prow),.stream(pstream),.lane(plane));
    lpu_miu_cfg_pkg::qout_t mq;lpu_miu_cfg_pkg::qin_t qfb;
    import lpu_program_load_pkg::*;
    localparam int IL=NI/2;
    wire [NI-1:0] cmd_valid,cmd_bad,consume,i_completed,i_failed,i_av,i_ar,i_rv,i_rr;
    lpu_miu_cfg_pkg::rd_req_t i_a[NI];lpu_miu_cfg_pkg::rd_rsp_t i_r[NI];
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
    assign start_ready=load_complete&&exec_ready;
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)prog_done<=0;else if(prog_reset)prog_done<=0;
      else if(program_running_o&&exec_idle&&drained&&!ctrl_fault&&!runtime_error)prog_done<=1;
    lpu_program_load_system #(.M(M),.F(ACTIVE_MEM_COLUMNS),.MXMS(PROGRAM_MXMS_PER_HEMISPHERE),
      .VECTOR(ENABLE_SXM_VXM_EXECUTION),.MEM_DEPTH(PROGRAM_MEM_IMEM_DEPTH),.MXM_DEPTH(PROGRAM_MXM_IMEM_DEPTH),
      .SXM_DEPTH(PROGRAM_SXM_IMEM_DEPTH),.VXM_DEPTH(PROGRAM_VXM_IMEM_DEPTH)) u_program_load(
      .clk_i,.rst_ni,.clear_i(prog_reset),.cmd_valid,.cmd_bad,.cmd(miu_imeta_o),.consume,.completed(i_completed),.failed(i_failed),
      .events(miu_events_o),.signal_evt(i_signals),.av(i_av),.ar(i_ar),.a(i_a),.rv(i_rv),.rr(i_rr),.r(i_r),
      .valid_o(rec_valid),.ready_i(rec_ready),.rec_o(records),.sink_fault,.chain_idle,.route_fault,.rings_idle,
      .i_pending_bytes_o(i_pending_bytes),.i_wait_o(i_wait),.program_load_complete_o(load_complete),
      .quiescent_o(prog_quiet),.first_fault_o(first_fault));
    lpu_program_distribute_system #(.M(M),.F(ACTIVE_MEM_COLUMNS),.MXMS(PROGRAM_MXMS_PER_HEMISPHERE),.VECTOR(ENABLE_SXM_VXM_EXECUTION))
      u_program_distribute(.clk_i,.rst_ni,.clear_i(prog_reset),.valid_i(rec_valid),.ready_o(rec_ready),.rec_i(records),
      .bank_valid_o(bank_valid),.bank_ready_i(bank_ready),.region_o(region),.outer_valid_o(outer_valid),.outer_ready_i(outer_ready),
      .outer_o(outer),.vx_valid_o(vx_valid),.vx_ready_i(vx_ready),.vx_o(vx),.idle_o(chain_idle),.fault_o(route_fault));
    // Debug taps observe accepted records, never drive the program path.
    assign miu_icmd_o=consume;assign miu_ifail_o=i_failed;
    for(genvar l=0;l<NI;l++)begin
      assign miu_iwrite_o[l]=rec_valid[l]&&rec_ready[l]&&!records[l].prime;
      assign miu_iwords_o[l]={128'b0,records[l].data};assign miu_iaddr_o[l]=records[l].addr;
      assign miu_icount_o[l]=2'(miu_iwrite_o[l]);
    end
    lpu_miu_dma_planes #(.M(M),.T(T),.F(ACTIVE_MEM_COLUMNS),.ROWS(NATIVE_MEM_ROWS),.RT(DMA_RT),.Q(DMA_Q),
      .ARM(ENABLE_SOC_ARM_CTRL)) u_miu_planes(
      .clk_i,.rst_ni,.awvalid(miu_ctrl_i.av),.wvalid(miu_ctrl_i.wv),.bready(miu_ctrl_i.br),
      .arvalid(miu_ctrl_i.rv),.rready(miu_ctrl_i.rr),.awaddr(miu_ctrl_i.wa),.araddr(miu_ctrl_i.ra),
      .wdata(miu_ctrl_i.data),.wstrb(miu_ctrl_i.strb),.awready(miu_ctrl_o.ar),.wready(miu_ctrl_o.wr),
      .bvalid(miu_ctrl_o.bv),.arready(miu_ctrl_o.rar),.rvalid(miu_ctrl_o.rv),
      .bresp(miu_ctrl_o.b),.rresp(miu_ctrl_o.r),.rdata(miu_ctrl_o.data),
      .marv(mav),.mrr,.mawv,.mwv,.mbr,.isolated(miu_isolated_o),.marr,.mrv,.mawr,.mwr,.mbv,.mar,.maw,.mw,.mr,.mb,
      .cmd_valid,.cmd_bad,.cmd(miu_imeta_o),.consume,.i_completed,.i_failed,.i_signals,.i_av,.i_ar,.i_a,.i_rv,.i_rr,.i_r,
      .i_pending_bytes,.i_wait,.first_fault,.start_ready,.prog_running(program_running_o),.prog_done,.prog_quiet,.prog_start,.prog_reset,.rings_idle,
      .mem_req(mreq),.mem_write(mwrite),.mem_bank(mbank),.mem_stream(mstream),.mem_row(mrow),
      .mem_data(mdin),.mem_q(mdout),.mem_ready(mready),.mem_ret(mret),.mem_err(merr),
      .p_req(miu_p_req_o),.p_ready(miu_p_ready_i),.p_addr(miu_p_addr_o),.p_rvalid(miu_p_rvalid_i),.p_r(miu_p_rsp_i),
      .p_rready(miu_p_rready_o),.p_valid(miu_p_valid_o),.p_desc(miu_p_desc_o),.p_done(p_retired),
      .p_error(p_failed),.inflight(minflight),.external_claim(mforeign),.protect(mprotect),.readable(mreadable),.weight_wave,.weight_enabled((ENABLE_STATIC_WEIGHTS||ENABLE_SOC_ARM_CTRL)),
      .irq(miu_irq_o),.q_enabled(ENABLE_QCTL),.qfb,.qctl(mq),.event_status(miu_events_o));
    lpu_peer_subsystem #(.RING_ONLY(1),.ENABLE_PEER(ENABLE_PEER),.T(T),.W(W),.NATIVE_MEM_ROWS(NATIVE_MEM_ROWS),
      .ACTIVE_MEM_COLUMNS(ACTIVE_MEM_COLUMNS)) u_peer_subsystem(
      .clk_i,.rst_ni,.permit(ppermit),.peer_cmd_valid_i(pissue),.peer_send_i(psend),.peer_hem_i(phem),
      .peer_bank_i(pbank),.peer_row_i(prow),.peer_sr_i(pstream),.peer_lane_i(plane),.peer_result_ready_i(pack),
      .peer_cmd_ready_o(ep_ready),.peer_result_o(ep_result),.peer_error_o(ep_error),.peer_result_sr_o,
      .peer_busy_o,.peer_result_lane_o(),.peer_rx_valid_i,.peer_rx_data_i,.peer_tx_ready_i,.peer_tx_valid_o,
      .peer_tx_data_o,.peer_rx_ready_o,.peer_rx_credit_o,.peer_req,.peer_write,.peer_hem,.peer_bank,.peer_row,.peer_payload,
      .peer_ready(dm_ready[peer_hem]),.peer_return(dm_ret[peer_hem]),.native_err(dm_err[peer_hem]),.mem_q(dm_data[peer_hem]));

    // Global units are singletons. H=0 is east; H=1 is west.
    wire [1:0] half_ready,half_idle,half_busy,half_frontend_fault,half_conflict;
    wire [2*T*32-1:0] mem_to_vxm_west_valid, vxm_to_mem_east_valid;
    wire [2*T*32*64-1:0] mem_to_vxm_west_data, vxm_to_mem_east_data;
    wire vxm_busy, vxm_stream_conflict, raw_ready, raw_idle, raw_fault, raw_sink_ready;
    wire qctl_all_primed, qctl_all_done;
    wire [QCTL_QUEUE_COUNT-1:0] qctl_scheduler_enable;
    wire [QCTL_QUEUE_COUNT*32-1:0] qctl_queue_cycle;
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
        // Each MXM class has four global slots, two per side (unused slots stay reserved).
        wire [9:0] half_mxm_active,half_mxm_enable;
        wire [319:0] half_mxm_cycle;
        for(genvar k=0;k<10;k++) begin : g_mxm_control
            localparam integer QID=lpu_pkg::MEM_BANK_COUNT+4*(k/2)+2*h+k%2;
            if(QID<QCTL_QUEUE_COUNT) begin
                assign half_mxm_active[k]=qctl_queue_active_o[QID];
                assign half_mxm_enable[k]=qctl_scheduler_enable[QID];
                assign half_mxm_cycle[32*k+:32]=qctl_queue_cycle[32*QID+:32];
            end else begin
                assign {half_mxm_active[k],half_mxm_enable[k],half_mxm_cycle[32*k+:32]}='0;
            end
        end
        lpu_hemisphere #(.M(M),.H(h), .DMA_TILES(T), .PACKED_MEM_ROW_BITS(PACKED_MEM_ROW_BITS),
            .MEM_IMEM_DEPTH(PROGRAM_MEM_IMEM_DEPTH),.MXM_IMEM_DEPTH(PROGRAM_MXM_IMEM_DEPTH),
            .SXM_IMEM_DEPTH(PROGRAM_SXM_IMEM_DEPTH),.MEM_DEPTH_ROWS(NATIVE_MEM_ROWS),
            .ACTIVE_CONTEXTS(PROGRAM_ACTIVE_CONTEXTS),.ACTIVE_MEM_COLUMNS(ACTIVE_MEM_COLUMNS),
            .MXM_ACCUMULATOR_BLOCK_COUNT(MXM_ACCUMULATOR_BLOCK_COUNT),.ENABLE_SXM_VXM_EXECUTION(ENABLE_SXM_VXM_EXECUTION),
            .QCTL_QUEUE_COUNT(QCTL_QUEUE_COUNT)) u_half (
            .clk_i,
            .rst_ni,
            .peer_req_i(peer_req && peer_hem==h),
            .program_reset_i(prog_reset),.run_i(program_running_o),.cycle_i(schedule_cycle),
            .bank_valid_i(bank_valid[h*104+:104]),.bank_ready_o(bank_ready[h*104+:104]),.region_i(region[h*IL*7+:IL*7]),
            .detail_o(half_detail[h]),.outer_i(outer[h*IL+:IL]),.outer_valid_i(outer_valid[h*IL+:IL]),.outer_ready_o(outer_ready[h*IL+:IL]),
            .miu_v(mreq[h*MW+:MW]),.miu_w(mwrite[h*MW+:MW]),.miu_lease(mlease[h*MW+:MW]),
            .miu_bank(mbank[h*MW+:MW]),.miu_sr(mstream[h*MW+:MW]),.miu_row(mrow[h*MW+:MW]),
            .miu_payload(mdin[h*MW+:MW]),.miu_value(mdout[h*MW+:MW]),
            .miu_ready(mready[h*MW+:MW]),.miu_ret(mret[h*MW+:MW]),.miu_err(merr[h*MW+:MW]),
            .peer_write_i(peer_write),.peer_stream_i(peer_result_sr_o),
            .peer_bank_i(peer_bank),.peer_row_i(peer_row),.peer_wdata_i(peer_payload),
            .peer_ready_o(dm_ready[h]),
            .peer_ret_o(dm_ret[h]),
            .peer_err_o(dm_err[h]),
            .peer_rdata_o(dm_data[h]),
            .mem_active_i(qctl_queue_active_o[h*(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)+:(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)]),
            .mem_enable_i(qctl_scheduler_enable[h*(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)+:(lpu_pkg::MEM_BANKS_PER_HEMISPHERE)]),
            .mem_cycle_i(qctl_queue_cycle[h*(lpu_pkg::MEM_BANKS_PER_HEMISPHERE*32)+:(lpu_pkg::MEM_BANKS_PER_HEMISPHERE*32)]),
            .mxm_active_i(half_mxm_active),
            .mxm_enable_i(half_mxm_enable),
            .mxm_cycle_i(half_mxm_cycle),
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

        assign qfb='{active:228'(qctl_queue_active_o),er:fabric_ready,pr:qctl_partition_ready_o,lr:qctl_load_ready_o,
          receipt:qctl_receipt_valid_o,primed:qctl_all_primed,done:qctl_all_done,fault:qctl_fault_o,
          tag:qctl_receipt_tag_o,generation:qctl_receipt_generation_o,edge_stamp:qctl_receipt_cycle_o};
        if(ENABLE_QCTL)begin : gen_qctl
            lpu_qctl_global_subsystem #(
                .POOL_DEPTH(512),
                .QUEUE_COUNT(QCTL_QUEUE_COUNT),
                .QUEUE_ENTRY_LIMIT(16),
                .CACHE_DEPTH(4)
            ) u_qctl_fabric (
                .clk_i,
                .rst_ni,
                .clear_i(mq.clear_epoch),
                .run_i(mq.run),
                .load_mode_i(mq.load_mode),
                .partition_valid_i(mq.pv),
                .partition_ready_o(qctl_partition_ready_o),
                .partition_queue_i(mq.queue_id),
                .partition_base_i(mq.base_idx),
                .partition_count_i(mq.count),
                .partition_generation_i(mq.gen),
                .load_valid_i(mq.lv),
                .load_ready_o(qctl_load_ready_o),
                .load_address_i(mq.word_addr),
                .load_data_i(mq.word_data),
                .event_valid_i(mq.event_v),
                .event_mask_i(QCTL_QUEUE_COUNT'(mq.mask)),
                .event_generation_i(mq.gen),
                .event_phase_i(1'b1),
                .receipt_valid_o(qctl_receipt_valid_o),
                .receipt_ready_i(1'b1),
                .receipt_tag_o(qctl_receipt_tag_o),
                .receipt_generation_o(qctl_receipt_generation_o),
                .receipt_cycle_o(qctl_receipt_cycle_o),

                .event_ready_o(fabric_ready),
                .event_tag_i(mq.tag),
                .sync_valid_i(qctl_sync_valid_i),
                .sync_ready_o(qctl_sync_ready_o),
                .notify_valid_o(qctl_notify_valid_o),
                .notify_ready_i(qctl_notify_ready_i),
                .mem_packet_valid_o(qctl_mem_packet_valid_o),
                .mem_packet_ordinal_o(qctl_mem_packet_ordinal_o),
                .mem_packet_retired_i(qctl_mem_packet_retired_i),
                .queue_active_o(qctl_queue_active_o),
                .scheduler_enable_o(qctl_scheduler_enable),
                .queue_cycle_o(qctl_queue_cycle),
                .wait_event_blocked_o(qctl_wait_event_blocked_o),
                .wait_event_tag_o(qctl_wait_event_tag_o),
                .primed_o(qctl_primed_o),
                .done_o(qctl_done_o),
                .all_primed_o(qctl_all_primed),
                .all_done_o(qctl_all_done),
                .fault_o(qctl_fault_o),
                .fault_code_o(qctl_fault_code_o)
            );
        end
        else begin : gen_no_qctl
            assign qctl_partition_ready_o = 1'b0;
            assign qctl_load_ready_o = 1'b0;
            assign fabric_ready = '0;
            assign qctl_receipt_valid_o='0;
            assign qctl_receipt_tag_o='0;
            assign qctl_receipt_generation_o='0;
            assign qctl_receipt_cycle_o='0;

            assign qctl_sync_ready_o = '0;
            assign qctl_notify_valid_o = '0;
            assign qctl_mem_packet_valid_o = '0;
            assign qctl_mem_packet_ordinal_o = '0;
            assign qctl_queue_active_o = '0;
            assign qctl_scheduler_enable = '0;
            assign qctl_queue_cycle = '0;
            assign qctl_wait_event_blocked_o = '0;
            assign qctl_wait_event_tag_o = '0;
            assign qctl_primed_o = '1;
            assign qctl_done_o = '1;
            assign qctl_all_primed = 1'b1;
            assign qctl_all_done = 1'b1;
            assign qctl_fault_o = 1'b0;
            assign qctl_fault_code_o = '0;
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
endmodule
