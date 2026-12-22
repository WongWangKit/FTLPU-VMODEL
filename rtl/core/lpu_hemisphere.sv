// One physical side: local program writes, queue clocks, execution and stream wiring.
module lpu_hemisphere #(
    parameter int M=6,localparam int IL=lpu_dma_abi_pkg::reasm_per_hem(M),
    parameter integer H = 0,
    parameter integer PACKED_MEM_ROW_BITS = 13,
    parameter integer DMA_TILES=4,
    localparam integer ACTIVE_MXMS=lpu_pkg::mxms_per_hemisphere(DMA_TILES),
    parameter integer MEM_IMEM_DEPTH = 131072,
    parameter integer MXM_IMEM_DEPTH = 65536,
    parameter integer SXM_IMEM_DEPTH = 1024,
    parameter integer ACTIVE_CONTEXTS = 4,
    parameter integer MEM_DEPTH_ROWS = lpu_pkg::SRAM_DEPTH_ROWS,
    parameter integer ACTIVE_MEM_COLUMNS = 52,
    parameter integer MXM_ACCUMULATOR_BLOCK_COUNT = lpu_pkg::MXM_ACCUMULATOR_BLOCK_COUNT,
    parameter bit ENABLE_SXM_VXM_EXECUTION = 1'b1,
    parameter integer QCTL_QUEUE_COUNT = 228,
    parameter bit ENABLE_QCTL = 0
) (
    input logic clk_i,
    input logic rst_ni,
    input logic program_reset_i,run_i,input logic [31:0] cycle_i,
    input logic [103:0] bank_valid_i,output wire [103:0] bank_ready_o,
    input lpu_program_load_pkg::record_t [IL*7-1:0] region_i,
    input logic [IL-1:0] outer_valid_i,output wire [IL-1:0] outer_ready_o,
    input lpu_program_load_pkg::record_t [IL-1:0] outer_i,
    input lpu_dma_topology_pkg::native_req_t [19:0] req_i,
    output lpu_dma_topology_pkg::native_rsp_t [19:0] rsp_o,
    input lpu_dma_topology_pkg::window_t window_i,input logic window_valid_i,output wire window_ready_o,
    output wire phase_ready_o,input wire phase_permit_i,phase_start_i,input logic [63:0] generation_i,input logic [31:0] phase_i,
    input wire [2*ACTIVE_MEM_COLUMNS-1:0] page_owned_i,page_readable_i,
    output wire [2*ACTIVE_MEM_COLUMNS-1:0] reader_mask_o,reader_enter_o,compute_tail_o,
    output wire native_idle_o,native_fault_o,output wire [39:0] released_o,
    input lpu_dma_abi_pkg::qout_t cfg,
    input lpu_qctl_pkg::control_t ctl,input lpu_qctl_pkg::load_t load,
    input logic [113:0] sync_i,notify_ready,retired,
    output wire [113:0] active,primed,done,waiting,sync_ready,notify_v,packet,fire,
    output wire [113:0][31:0] wait_tag,ordinal,
    input logic [1:0] qwrite,qlast,input logic [1:0][7:0] qid,
    input logic [1:0][8:0] qaddr,input logic [1:0][95:0] qdata,
    output wire [1:0] wrote,output lpu_qctl_pkg::feedback_t fb,
    output logic half_ready_o,
    output logic half_idle_o,
    output logic half_busy_o,
    output logic half_frontend_fault_o,output lpu_program_load_pkg::fault_t detail_o,
    output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE-1:0] local_mem_issue_valid_o,
    output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE*lpu_pkg::MEM_INSTRUCTION_WIDTH-1:0] local_mem_issue_instruction_o,
    output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE*32-1:0] local_mem_issue_cycle_o,
    output logic [2-1:0] local_mxm_load_issue_valid_o,
    output logic [58-1:0] local_mxm_load_issue_instruction_o,
    output logic [64-1:0] local_mxm_load_issue_cycle_o,
    output logic [2-1:0] local_mxm_dequant_issue_valid_o,
    output logic [32-1:0] local_mxm_dequant_issue_instruction_o,
    output logic [64-1:0] local_mxm_dequant_issue_cycle_o,
    output logic [2-1:0] local_mxm_compute_issue_valid_o,
    output logic [98-1:0] local_mxm_compute_issue_instruction_o,
    output logic [64-1:0] local_mxm_compute_issue_cycle_o,
    output logic [DMA_TILES*32-1:0] mem_east_edge_valid_o,
    output logic [DMA_TILES*32*64-1:0] mem_east_edge_data_o,
    input logic [DMA_TILES*32-1:0] mem_west_edge_valid_i,
    input logic [DMA_TILES*32*64-1:0] mem_west_edge_data_i,
    output logic [DMA_TILES*32-1:0] mem_west_edge_valid_o,
    output logic [DMA_TILES*32*64-1:0] mem_west_edge_data_o,
    input logic [DMA_TILES*32-1:0] vxm_to_mem_east_valid,
    input logic [DMA_TILES*32*64-1:0] vxm_to_mem_east_data,
    output logic [DMA_TILES*32-1:0] mem_to_vxm_west_valid,
    output logic [DMA_TILES*32*64-1:0] mem_to_vxm_west_data,
    output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE-1:0] mem_fault_o,
    output logic sxm_fault_o,
    output logic mxm_fault_o,
    output logic local_conflict_o
);
    import lpu_program_load_pkg::*;
    wire [113:0][31:0] cycles;
    wire [113:0] ce;
    wire [103:0] mem_active_i=active[103:0],mem_enable_i=ce[103:0];
    wire [3327:0] mem_cycle_i=cycles[103:0];
    wire [9:0] mxm_active_i=active[113:104],mxm_enable_i=ce[113:104];
    wire [319:0] mxm_cycle_i=cycles[113:104];
    wire [103:0] packet_retired,packet_fault;
    if(ENABLE_QCTL)begin:g_qctl
      // The external one-bit legacy input has no generation or ordinal. It
      // cannot acknowledge the local packet or advance a second endpoint.
      lpu_qctl_pkg::feedback_t status;
      always_comb begin
        fb=status;
        for(int b=0;b<2*ACTIVE_MEM_COLUMNS;b++)if(packet_fault[b]&&!fb.error)begin
          fb.error=1;fb.error_code=8'h48;fb.error_qid=8'(104*H+b);
        end
      end
      lpu_qctl_half #(.H(H)) queues(.clk_i,.rst_ni,.cfg,.ctl,.load,.sync_i,.notify_ready,
        .retired({10'd0,packet_retired}),
        .active,.ce,.primed,.done,.waiting,.sync_ready,.notify_v,.packet,.fire,.cycles,.wait_tag,.ordinal,
        .qwrite,.qlast,.qid,.qaddr,.qdata,.wrote,.fb(status));
    end else begin:g_no_qctl
      assign {active,ce,waiting,sync_ready,notify_v,packet,fire,cycles,wait_tag,ordinal,wrote,fb}='0;
      assign {primed,done}='1;
    end
    wire mem_frontends_ready, mem_frontends_idle, mem_execution_busy, mem_frontend_fault;
    wire [1:0] mxm_execution_busy;
    wire [5:0] mem_frontend_fault_code;
    wire [12:0] launch, enqueue, lr, er, cal_ready, cal_idle, cal_fault;
    fault_t mem_error,local_error[13];
    always_comb begin detail_o=mem_error;
      for(int j=12;j>=0;j--)if(local_error[j].valid)detail_o=local_error[j];
    end
    wire [1:0] mxm_tail;
    logic [12:0][31:0] issue_stamp;
    wire [127:0] word_q[13]; wire [31:0] aux_q[13];
    wire sxm_busy, edge_execution_busy;
    assign half_ready_o = mem_frontends_ready && (&cal_ready);
    assign half_idle_o = mem_frontends_idle && (&cal_idle);
    assign half_busy_o = sxm_busy || mem_execution_busy || (|mxm_execution_busy) || edge_execution_busy;
    assign half_frontend_fault_o = (|cal_fault) || mem_frontend_fault;
    wire [1:0] sxm_write,sxm_prime,sx_last;wire [1:0][16:0] sx_addr;
    wire [1:0][95:0] sx_data;wire [1:0][3:0] sx_strb;
    wire [12:0] accepted;
    for(genvar l=0;l<IL;l++)begin:g_outer_ready
      wire [12:0] owned;
      for(genvar q=0;q<13;q++)assign owned[q]=((q<2?q:(q>=3?(q-3)/5:0))%IL==l)&&accepted[q];
      assign outer_ready_o[l]=|owned;
    end
      wire [31:0] sxm_ops;
      for(genvar q=0;q<13;q++)begin:g_queue
        localparam int ID=q<3?0:(q-3)/5;
        localparam int MXM_SLOT=q<3?0:(q-3)%5;
        localparam logic [3:0] M=MXM_SLOT==0?PROGRAM_TARGET_MXM_LOAD:
                                 MXM_SLOT==1?PROGRAM_TARGET_MXM_PARAM_LOAD:
                                 MXM_SLOT==2?PROGRAM_TARGET_MXM_DEQUANT:
                                 MXM_SLOT==3?PROGRAM_TARGET_MXM_COMPUTE:
                                 PROGRAM_TARGET_MXM_BACKEND;
        localparam int KIND=q<3?-1:
                            MXM_SLOT==0?lpu_mxm_isa_pkg::MXM_QUEUE_LOAD:
                            MXM_SLOT==1?lpu_mxm_isa_pkg::MXM_QUEUE_PARAM_LOAD:
                            MXM_SLOT==2?lpu_mxm_isa_pkg::MXM_QUEUE_DEQUANT:
                            MXM_SLOT==3?lpu_mxm_isa_pkg::MXM_QUEUE_COMPUTE:
                            lpu_mxm_isa_pkg::MXM_QUEUE_BACKEND;
        localparam int L=(q<2?q:ID)%IL;
        wire record_t r=outer_i[L];
        wire hit=q<2?(r.dest[11:8]==(q==0?PROGRAM_TARGET_SXM_TRANSPOSE:PROGRAM_TARGET_SXM_PERMUTE)&&r.dest[7:0]==0):
                  (r.dest[11:8]==M&&int'(r.dest[7:0])==ID);
        assign local_error[q]='{cal_fault[q],q<2?(q==0?PROGRAM_TARGET_SXM_TRANSPOSE:PROGRAM_TARGET_SXM_PERMUTE):M,8'(ID),PROGRAM_FAULT_COMMIT};
        if(q<3)begin assign lr[q]=1;assign er[q]=1;end
        assign enqueue[q]=(q>=3) && launch[q];
        localparam integer QID=(MXM_SLOT==0?208:MXM_SLOT==1?220:MXM_SLOT==2?212:MXM_SLOT==3?216:224)+2*H+ID;
        localparam integer LOCAL_CTL=(MXM_SLOT==0?0:MXM_SLOT==1?6:MXM_SLOT==2?2:MXM_SLOT==3?4:8)+ID;
        if(q<3 || ID>=ACTIVE_MXMS)assign issue_stamp[q]=0;
        if(q<2 && ENABLE_SXM_VXM_EXECUTION)begin:g_sxm_route
          assign accepted[q]=hit&&!run_i;
          assign sxm_write[q]=outer_valid_i[L]&&accepted[q]&&!r.prime;
          assign sxm_prime[q]=outer_valid_i[L]&&accepted[q]&&r.prime;
          assign {sx_last[q],sx_addr[q],sx_data[q],sx_strb[q]}={r.last,r.addr,r.data[95:0],r.strb};
          assign word_q[q]={112'b0,sxm_ops[q*16+:16]};assign aux_q[q]='0;
        end else if (q>=3 && ID<ACTIVE_MXMS) begin:g_mxm_frontend
          wire [48:0] instruction;wire writable,primable;
          assign accepted[q]=hit&&(cal_fault[q]||(r.prime?primable:writable));
          lpu_mxm_local_imem_frontend #(.TARGET_KIND(M),.IMEM_DEPTH(MXM_IMEM_DEPTH),.ACTIVE_CONTEXTS(ACTIVE_CONTEXTS)) target(
            .clk_i,.rst_ni,.program_reset_i,.clear_i(1'b0),
            .load_valid_i(outer_valid_i[L]&&hit&&!r.prime),.load_ready_o(writable),
            .load_address_i(r.addr),.load_data_i(r.data),.load_strb_i(r.strb),.load_last_i(r.last),
            .prime_valid_i(outer_valid_i[L]&&hit&&r.prime),.prime_ready_o(primable),
            .run_i(run_i&&(!mxm_active_i[LOCAL_CTL]||mxm_enable_i[LOCAL_CTL])),
            .schedule_cycle_i(mxm_active_i[LOCAL_CTL]?mxm_cycle_i[32*LOCAL_CTL+:32]:cycle_i),
            .issue_ready_i(er[q]&&lr[q]),.issue_valid_o(launch[q]),.issue_instruction_o(instruction),
            .issue_cycle_o(issue_stamp[q]),.configured_o(),.frontend_ready_o(cal_ready[q]),
            .frontend_idle_o(cal_idle[q]),.fault_o(cal_fault[q]),.fault_code_o());
          assign word_q[q]=128'(instruction);assign aux_q[q]=0;
        end else begin
          assign accepted[q]=0;
          assign {launch[q],word_q[q],aux_q[q],cal_fault[q]}='0;
          assign {cal_ready[q],cal_idle[q]}=2'b11;
        end
      end
            logic [DMA_TILES*32-1:0] mem_east_valid;
            logic [DMA_TILES*32*64-1:0] mem_east_data;
            logic [DMA_TILES*32-1:0] mem_west_valid;
            logic [DMA_TILES*32*64-1:0] mem_west_data;
            logic [DMA_TILES*32-1:0] sxm_east_valid;
            logic [DMA_TILES*32*64-1:0] sxm_east_data;
            logic [DMA_TILES*32-1:0] sxm_west_valid;
            logic [DMA_TILES*32*64-1:0] sxm_west_data;
            logic [DMA_TILES*32-1:0] mxm_west_valid;
            logic [DMA_TILES*32*64-1:0] mxm_west_data;
            logic [DMA_TILES*32-1:0] mxm_east_valid;
            logic [DMA_TILES*32*64-1:0] mxm_east_data;
            logic [2*DMA_TILES*32-1:0] local_mxm_west_valid;
            logic [2*DMA_TILES*32*64-1:0] local_mxm_west_data;
            logic [2*DMA_TILES*32-1:0] local_mxm_east_valid;
            logic [2*DMA_TILES*32*64-1:0] local_mxm_east_data;
            logic [1:0] local_mxm_fault;
            logic [1:0] local_mxm_conflict;
            logic mem_stream_conflict;
            logic sxm_stream_conflict;
            logic sxm_fault;
            logic mxm_stream_conflict;
            logic mxm_fault;

            wire [31:0] wt_cmd_valid,wt_foreign;
            wire [1023:0] wt_cmd;
            wire [DMA_TILES*32-1:0] wt_valid,wt_sample;
            wire [DMA_TILES*2048-1:0] wt_data;
            wire [DMA_TILES*4-1:0] wt_target;
            wire [3:0] wt_busy,wt_fault;
            lpu_mem_subsystem #(
                .M(M),.H(H),.ENABLE_QCTL(ENABLE_QCTL),
                .HAS_WRITETAP(1'b0),
        .PACKED_MEM_ROW_BITS(PACKED_MEM_ROW_BITS),
                .DMA_TILES(DMA_TILES),
                .IMEM_DEPTH(MEM_IMEM_DEPTH),
                .ACTIVE_CONTEXTS(ACTIVE_CONTEXTS),
                .DEPTH_ROWS(MEM_DEPTH_ROWS),
                .ACTIVE_COLUMNS(ACTIVE_MEM_COLUMNS)
            ) u_mem_subsystem (
                .program_reset_i,.run_i,.cycle_i,.mem_cycle_i,.region_i,.bank_valid_i,.bank_ready_o,
                .req_i,.rsp_o,.window_i,.window_valid_i,.window_ready_o,
                .page_owned_i,.page_readable_i,.reader_mask_o,.reader_enter_o,.compute_tail_o,
                .phase_ready_o,.phase_permit_i,.phase_start_i,.generation_i,.phase_i,.native_idle_o,.native_fault_o,.released_o,
                .wt_cmd_valid_i(wt_cmd_valid),.wt_cmd_i(wt_cmd),.wt_valid_i(wt_valid),.wt_data_i(wt_data),
                .wt_target_i(wt_target),.wt_sample_valid_o(wt_sample),.wt_foreign_cmd_o(wt_foreign),
                .wt_busy_o(wt_busy),.wt_fault_o(wt_fault),
                .clk_i,.rst_ni,
                .qctl_active_i(mem_active_i),
                .cfg,.packet(packet[103:0]),.ordinal(ordinal[103:0]),.packet_retired,.packet_fault,
                .qctl_scheduler_enable_i(mem_enable_i),

                .local_issue_valid_o(local_mem_issue_valid_o),
                .local_issue_instruction_o(local_mem_issue_instruction_o),
                .local_issue_cycle_o(local_mem_issue_cycle_o),
                .frontends_ready_o(mem_frontends_ready),
                .frontends_idle_o(mem_frontends_idle),
                .execution_busy_o(mem_execution_busy),
                .frontend_fault_o(mem_frontend_fault),.detail_o(mem_error),
                .frontend_fault_code_o(mem_frontend_fault_code),
                .east_edge_valid_i(vxm_to_mem_east_valid),
                .east_edge_data_i(vxm_to_mem_east_data),
                .east_edge_valid_o(mem_east_valid), .east_edge_data_o(mem_east_data),
                .west_edge_valid_i(sxm_west_valid), .west_edge_data_i(sxm_west_data),
                .west_edge_valid_o(mem_west_valid), .west_edge_data_o(mem_west_data),
                .mem_fault_o(mem_fault_o),
                .conflict_o(mem_stream_conflict)
            );

            if (ENABLE_SXM_VXM_EXECUTION) begin : gen_sxm_execution
            assign {wt_cmd_valid,wt_cmd,wt_valid,wt_data,wt_target}='0;
            lpu_sxm_subsystem #(.T(DMA_TILES),.DEPTH(SXM_IMEM_DEPTH)) u_sxm_subsystem (
                .clk(clk_i),.rst_n(rst_ni),.program_reset_i,.clear_queue_i('0),.run(run_i),.datapath_run(1'b1),
                .cycle(cycle_i),.wr(sxm_write),.prime(sxm_prime),.last(sx_last),.addr(sx_addr),
                .data(sx_data),.strb(sx_strb),.ops(sxm_ops),.issue(launch[1:0]),
                .ready(cal_ready[1:0]),.idle(cal_idle[1:0]),.front_fault(cal_fault[1:0]),.busy(sxm_busy),
                .ev(mem_east_valid),.ed(mem_east_data),.eo(sxm_east_valid),.de(sxm_east_data),
                .wv(mxm_west_valid),.wd(mxm_west_data),.wo(sxm_west_valid),.dw(sxm_west_data),
                .fault(sxm_fault),.conflict(sxm_stream_conflict));
            end else begin : gen_sxm_passive
                assign {wt_cmd_valid,wt_cmd,wt_valid,wt_data,wt_target}='0;
                assign sxm_busy=0;
                // Match the one-cycle pass-through of SXM with no issued work.
                always_ff @(posedge clk_i or negedge rst_ni) begin
                    if (!rst_ni) begin
                        sxm_east_valid <= '0;
                        sxm_west_valid <= '0;
                    end else begin
                        sxm_east_valid <= mem_east_valid;
                        sxm_west_valid <= mxm_west_valid;
                    end
                end
                always_ff @(posedge clk_i) begin
                    sxm_east_data <= mem_east_data;
                    sxm_west_data <= mxm_west_data;
                end
                assign sxm_fault = 1'b0;
                assign sxm_stream_conflict = 1'b0;
            end
            for(genvar local_mxm_gen = 0; local_mxm_gen < 2; local_mxm_gen = local_mxm_gen + 1)begin : gen_mxm
                localparam integer MXM_INDEX = local_mxm_gen;
                localparam Q=3+5*local_mxm_gen;
                  if (local_mxm_gen >= ACTIVE_MXMS) begin : g_unused
                    assign mxm_tail[MXM_INDEX]=0;
                    assign er[Q+:5]='0;
                    assign lr[Q+:5]='0;
                    assign local_mxm_east_valid[local_mxm_gen*DMA_TILES*32+:DMA_TILES*32]=sxm_east_valid;
                    assign {local_mxm_west_valid[local_mxm_gen*DMA_TILES*32+:DMA_TILES*32],
                            local_mxm_west_data[local_mxm_gen*DMA_TILES*2048+:DMA_TILES*2048],
                            local_mxm_east_data[local_mxm_gen*DMA_TILES*2048+:DMA_TILES*2048],
                            local_mxm_fault[local_mxm_gen],local_mxm_conflict[local_mxm_gen],mxm_execution_busy[MXM_INDEX]}='0;
                  end
                  if (local_mxm_gen < ACTIVE_MXMS) begin : g_native
                    wire [639:0] payload;
                  for(genvar j=0;j<5;j++)assign payload[j*128+:128]=word_q[Q+j];

                    lpu_mxm_native_stream #(.T(DMA_TILES)) u_execution(
                    .clk_i,.rst_ni,.run_i(1'b1),
                    .enqueue_i(enqueue[Q+:5]),.launch_i(launch[Q+:5]),
                    .payload_i(payload),.enqueue_ready_o(er[Q+:5]),.launch_ready_o(lr[Q+:5]),
                    .east_valid_i(sxm_east_valid),.east_data_i(sxm_east_data),
                    .west_valid_i(local_mxm_gen==0?mem_west_edge_valid_i:'0),
                    .west_data_i(mem_west_edge_data_i),
                    .east_valid_o(local_mxm_east_valid[local_mxm_gen*DMA_TILES*32+:DMA_TILES*32]),.east_data_o(local_mxm_east_data[local_mxm_gen*DMA_TILES*32*64+:DMA_TILES*32*64]),
                    .west_valid_o(local_mxm_west_valid[local_mxm_gen*DMA_TILES*32+:DMA_TILES*32]),.west_data_o(local_mxm_west_data[local_mxm_gen*DMA_TILES*32*64+:DMA_TILES*32*64]),
                    .fault_o(local_mxm_fault[local_mxm_gen]),.conflict_o(local_mxm_conflict[local_mxm_gen]),.busy_o(mxm_execution_busy[MXM_INDEX]),.tail_busy_o(mxm_tail[MXM_INDEX]));
                  end
                  begin : g_native_status
                  assign local_mxm_load_issue_valid_o[MXM_INDEX]=launch[Q];
                  assign local_mxm_load_issue_instruction_o[MXM_INDEX*29+:29]=29'(word_q[Q]);
                  assign local_mxm_load_issue_cycle_o[MXM_INDEX*32+:32]=issue_stamp[Q];
                  assign local_mxm_dequant_issue_valid_o[MXM_INDEX]=launch[Q+2];
                  assign local_mxm_dequant_issue_instruction_o[MXM_INDEX*16+:16]=16'(word_q[Q+2]);
                  assign local_mxm_dequant_issue_cycle_o[MXM_INDEX*32+:32]=issue_stamp[Q+2];
                  assign local_mxm_compute_issue_valid_o[MXM_INDEX]=launch[Q+3];
                  assign local_mxm_compute_issue_instruction_o[MXM_INDEX*49+:49]=49'(word_q[Q+3]);
                  assign local_mxm_compute_issue_cycle_o[MXM_INDEX*32+:32]=issue_stamp[Q+3];
                end
            end

            always_comb begin
                mxm_east_valid = local_mxm_east_valid[0+:DMA_TILES*32] & local_mxm_east_valid[DMA_TILES*32+:DMA_TILES*32];
                mxm_east_data = local_mxm_east_data[0+:DMA_TILES*32*64];
                mxm_west_valid = local_mxm_west_valid[0+:DMA_TILES*32];
                mxm_west_data = local_mxm_west_data[0+:DMA_TILES*32*64];
                mxm_stream_conflict = |local_mxm_conflict;
                for(integer stream_cell = 0; stream_cell < DMA_TILES*32; stream_cell = stream_cell + 1)begin
                    if(local_mxm_west_valid[DMA_TILES*32+stream_cell])begin
                        if(mxm_west_valid[stream_cell])begin
                            mxm_stream_conflict = 1'b1;
                        end
                        else begin
                            mxm_west_valid[stream_cell] = 1'b1;
                            mxm_west_data[stream_cell*64+:64] =
                                local_mxm_west_data[(DMA_TILES*32+stream_cell)*64+:64];
                        end
                    end
                end
                mxm_fault = |local_mxm_fault;
            end

            assign mem_east_edge_valid_o = mxm_east_valid;
            assign mem_east_edge_data_o = mxm_east_data;
            assign mem_west_edge_valid_o = mem_west_valid;
            assign mem_west_edge_data_o = mem_west_data;
            assign mem_to_vxm_west_valid = mem_west_valid;
            assign mem_to_vxm_west_data = mem_west_data;
            assign sxm_fault_o = sxm_fault;
            assign mxm_fault_o = mxm_fault;
            // Wait for values still travelling between units, as well as each unit’s busy signal.
            assign edge_execution_busy = (|mem_east_valid) ||
                (|mem_west_valid) || (|sxm_east_valid) || (|sxm_west_valid) ||
                (|local_mxm_east_valid) || (|local_mxm_west_valid);
            assign local_conflict_o = mem_stream_conflict | sxm_stream_conflict | mxm_stream_conflict;
endmodule
