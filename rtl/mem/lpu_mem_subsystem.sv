module lpu_mem_subsystem #(
    parameter int H=0,parameter bit ENABLE_QCTL=0,
    parameter int M=6,localparam int IL=lpu_dma_abi_pkg::reasm_per_hem(M),
	parameter bit HAS_WRITETAP=0,
	parameter integer PACKED_MEM_ROW_BITS = 13,
	parameter integer DMA_TILES = 4,
	parameter integer IMEM_DEPTH = 131072,
	parameter integer ACTIVE_CONTEXTS = 4,
	parameter integer FU_QUEUE_DEPTH = 16,
	parameter integer DEPTH_ROWS = 2048,
	parameter integer ACTIVE_COLUMNS = 52
) (
	input wire [31:0] wt_cmd_valid_i,
    input wire [1023:0] wt_cmd_i,
    input wire [DMA_TILES*32-1:0] wt_valid_i,
    input wire [DMA_TILES*2048-1:0] wt_data_i,
    input wire [4*DMA_TILES-1:0] wt_target_i,
    output wire [DMA_TILES*32-1:0] wt_sample_valid_o,
    output wire [31:0] wt_foreign_cmd_o,
    output wire [3:0] wt_busy_o,wt_fault_o,
    input logic clk_i,
    input logic program_reset_i,run_i,input logic [31:0] cycle_i,
    input logic [103:0] bank_valid_i,output wire [103:0] bank_ready_o,
    input lpu_program_load_pkg::record_t [IL*7-1:0] region_i,
    input logic [104*32-1:0] mem_cycle_i,
    input lpu_dma_topology_pkg::native_req_t [19:0] req_i,
    output lpu_dma_topology_pkg::native_rsp_t [19:0] rsp_o,
    input lpu_dma_topology_pkg::window_t window_i,input logic window_valid_i,output wire window_ready_o,
    output wire phase_ready_o,input wire phase_permit_i,phase_start_i,input logic [63:0] generation_i,input logic [31:0] phase_i,
    input wire [2*ACTIVE_COLUMNS-1:0] page_owned_i,page_readable_i,
    output wire [2*ACTIVE_COLUMNS-1:0] reader_mask_o,reader_enter_o,compute_tail_o,
    output wire native_idle_o,native_fault_o,output wire [39:0] released_o,
    input logic rst_ni,
    input lpu_dma_abi_pkg::qout_t cfg,
    input wire [103:0] packet,input wire [103:0][31:0] ordinal,
    output wire [103:0] packet_retired,packet_fault,
	input logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE-1:0] qctl_active_i,
	input logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE-1:0] qctl_scheduler_enable_i,

	output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE-1:0] local_issue_valid_o,
	output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE*lpu_pkg::MEM_INSTRUCTION_WIDTH-1:0] local_issue_instruction_o,
	output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE*32-1:0] local_issue_cycle_o,

	output logic frontends_ready_o,
	output logic frontends_idle_o,
	output logic execution_busy_o,
	output logic frontend_fault_o,output lpu_program_load_pkg::fault_t detail_o,
	output logic [5:0] frontend_fault_code_o,

	input logic [DMA_TILES*32-1:0] east_edge_valid_i,
	input logic [DMA_TILES*32*64-1:0] east_edge_data_i,
	output logic [DMA_TILES*32-1:0] east_edge_valid_o,
	output logic [DMA_TILES*32*64-1:0] east_edge_data_o,
	input logic [DMA_TILES*32-1:0] west_edge_valid_i,
	input logic [DMA_TILES*32*64-1:0] west_edge_data_i,
	output logic [DMA_TILES*32-1:0] west_edge_valid_o,
	output logic [DMA_TILES*32*64-1:0] west_edge_data_o,

	output logic [lpu_pkg::MEM_BANKS_PER_HEMISPHERE-1:0] mem_fault_o,
	output logic conflict_o
);
    /* verilator hier_block */
	import lpu_program_load_pkg::*;
	localparam integer QUEUE_COUNT = lpu_pkg::MEM_BANKS_PER_HEMISPHERE;
	localparam integer ACTIVE_BANKS = ACTIVE_COLUMNS * 2;

	logic [QUEUE_COUNT-1:0] frontend_ready;
	logic [QUEUE_COUNT-1:0] frontend_idle;
	logic [QUEUE_COUNT-1:0] frontend_fault;
	logic [QUEUE_COUNT*6-1:0] frontend_fault_code;
	logic [QUEUE_COUNT-1:0] execution_issue_valid;
	logic [QUEUE_COUNT-1:0] execution_issue_ready;
	logic [QUEUE_COUNT*lpu_pkg::MEM_INSTRUCTION_WIDTH-1:0] execution_issue_instruction;
	assign frontends_ready_o = &frontend_ready;
	assign frontends_idle_o = (&frontend_idle);
	always_comb begin detail_o='0;
      for(int q=ACTIVE_BANKS-1;q>=0;q--)if(frontend_fault[q])
        detail_o='{1'b1,PROGRAM_TARGET_MEM,8'(q),frontend_fault_code[q*6+:6]};
    end
    assign frontend_fault_o = (|frontend_fault) || (|mem_fault_o);
	assign frontend_fault_code_o = (|mem_fault_o) ? 6'd3 :
		(((|frontend_fault)) ? 6'd2 : 6'd0);
    wire [ACTIVE_BANKS-1:0] packet_lock,transport_busy,packet_issue_fault;

    generate
        for(genvar q=0;q<ACTIVE_BANKS;q++)begin:gen_bank
          wire packet_cmd;
          wire [31:0] packet_word;
          if(ENABLE_QCTL)begin:g_transport
            lpu_qctl_mem_transport #(.QID(104*H+q),.ROWS(DEPTH_ROWS)) packets(
              .clk_i,.rst_ni,.cfg,.request(packet[q]),.ordinal(ordinal[q]),
              .issue_ready(!transport_busy[q]&&!local_issue_valid_o[q]),
              .issue_fault(packet_issue_fault[q]),.issue_valid(packet_cmd),
              .instruction(packet_word),.reserved(packet_lock[q]),
              .retired(packet_retired[q]),.fault(packet_fault[q]));
          end else assign {packet_cmd,packet_word,packet_lock[q],packet_retired[q],packet_fault[q]}='0;
          // CE stalls the compute context. A previous Native owner may
          // finish its grant; no new owner can pass the reservation.
          wire admit=packet_cmd&&!transport_busy[q]&&!local_issue_valid_o[q];
          assign execution_issue_valid[q]=admit||local_issue_valid_o[q];
          assign execution_issue_instruction[q*32+:32]=admit?packet_word:local_issue_instruction_o[q*32+:32];
          wire record_t r=region_i[7*(q%IL)+q/16];
          wire lr,pr;
          assign bank_ready_o[q]=frontend_fault[q]||(r.prime?pr:lr);
          lpu_mem_local_imem_frontend #(.IMEM_DEPTH(IMEM_DEPTH),.PACKED_MEM_ROW_BITS(PACKED_MEM_ROW_BITS),
            .ACTIVE_CONTEXTS(ACTIVE_CONTEXTS)) target(.clk_i,.rst_ni,.program_reset_i,.clear_i(1'b0),
            .load_valid_i(bank_valid_i[q]&&!r.prime),.load_ready_o(lr),
            .load_imem_address_i(r.addr),.load_data_i(r.data),.load_strb_i(r.strb),.load_last_i(r.last),
            .prime_valid_i(bank_valid_i[q]&&r.prime),.prime_ready_o(pr),
            .run_i(run_i&&(!qctl_active_i[q]||qctl_scheduler_enable_i[q])),
            .schedule_cycle_i(qctl_active_i[q]?mem_cycle_i[q*32+:32]:cycle_i),
            .mem_issue_valid_o(local_issue_valid_o[q]),.mem_issue_ready_i(execution_issue_ready[q]),
            .mem_issue_instruction_o(local_issue_instruction_o[q*32+:32]),.mem_issue_cycle_o(local_issue_cycle_o[q*32+:32]),
            .physical_write_o(),.configured_o(),.frontend_ready_o(frontend_ready[q]),
            .frontend_idle_o(frontend_idle[q]),.fault_o(frontend_fault[q]),.fault_code_o(frontend_fault_code[q*6+:6]));
        end
		// Reduced physical profiles do not instantiate phantom instruction RAMs.
		// Their global IDs remain reserved and Program Load rejects them above.
		for(genvar q = ACTIVE_BANKS; q < QUEUE_COUNT; q++)begin : gen_inactive_bank
            assign {execution_issue_valid[q],execution_issue_instruction[q*32+:32],packet_retired[q],packet_fault[q]}='0;
            assign bank_ready_o[q]=0;
			assign frontend_ready[q] = 1'b1;
			assign frontend_idle[q] = 1'b1;
			assign frontend_fault[q] = 1'b0;
			assign frontend_fault_code[q*6+:6] = '0;
			assign local_issue_valid_o[q] = 1'b0;
			assign local_issue_instruction_o[q*32+:32] = '0;
			assign local_issue_cycle_o[q*32+:32] = '0;
		end
	endgenerate

    // The local native interface is authoritative: no 47/64-bit translator.
    logic [ACTIVE_BANKS-1:0] native_bank_fault;
    localparam T=DMA_TILES;
    logic [2*16*T-1:0] srf_collision;
    logic [ACTIVE_COLUMNS*2*T-1:0] internal_collision;
    logic [2*16*T*32-1:0] sr_valid;
    logic [ACTIVE_BANKS*T-1:0] normal_write_committed;
    logic [ACTIVE_BANKS-1:0] wave_cmd;
    logic [T*32-1:0] wave_valid,ev,wv;
    logic [T*32*64-1:0] wave_data,ed,wd;
    wire [ACTIVE_BANKS-1:0][31:0] wave_inst;
    logic [ACTIVE_BANKS*32-1:0] bank_inst;
    wire [ACTIVE_BANKS-1:0] reserved;
    lpu_dma_native_transport #(.T(T),.F(ACTIVE_COLUMNS)) u_native_transport(
      .clk_i,.rst_ni,.req_i,.rsp_o,.window_i,.window_valid_i,.window_ready_o,
      .phase_ready_o,.phase_permit_i,.phase_start_i,.generation_i,.phase_i,.idle_o(native_idle_o),.fault_o(native_fault_o),.released_o,
      .reserved_i(reserved),.bank_busy_o(transport_busy),.committed(normal_write_committed),.bank_fault(native_bank_fault),
      .east_v(ev),.east_d(ed),.collision(conflict_o),.cmd_v(wave_cmd),.cmd(wave_inst),
      .west_v(wave_valid),.west_d(wave_data));
    wire [ACTIVE_BANKS-1:0] bank_valid,bank_clash,denied;
    for(genvar k=0;k<ACTIVE_BANKS;k++)begin:g_bank_mux
      localparam WG=(ACTIVE_BANKS-1-k)/8;
      localparam Q=WG*8+k%8;
      // An invalid overlapping grant cannot overwrite a scheduled FU operation.
      // conflict_o flags the colliding DMA wave; keep the compute instruction.
      // A long MEM command is relayed three cycles per tile hop (bit 30).
      // Count from the real issue, not the queue CE or notification time.
      localparam int DRAIN=3*(T-1)+2;
      logic [DRAIN-1:0] tail;
      wire read_op=execution_issue_instruction[k*32+:3] inside {lpu_pkg::MEM_READ,lpu_pkg::MEM_DIAGONAL_READ};
      wire wt;
      if(HAS_WRITETAP && WG<4)assign wt=wt_cmd_valid_i[Q];
      else assign wt=0;
      assign denied[k]=page_owned_i[k]&&(wt || (execution_issue_valid[k]&&(!page_readable_i[k]||!read_op)));
      assign packet_issue_fault[k]=native_bank_fault[k]||denied[k]||bank_clash[k]||
        (packet_lock[k]&&local_issue_valid_o[k]);
      assign reader_enter_o[k]=execution_issue_valid[k]&&read_op&&!denied[k]&&!bank_clash[k];
      assign compute_tail_o[k]=(|tail)||execution_issue_valid[k]||wt||packet_lock[k]||(ENABLE_QCTL&&packet[k]);
      assign reader_mask_o[k]=compute_tail_o[k] || (run_i&&!frontend_idle[k]);
      always_ff @(posedge clk_i or negedge rst_ni)
        if(!rst_ni)tail<='0;
        else tail<={tail[DRAIN-2:0],execution_issue_valid[k]||wt};
      wire granted_wave=wave_cmd[k]&&!execution_issue_valid[k];
      wire native_valid=granted_wave || execution_issue_valid[k];
      wire [31:0] native_inst=wave_inst[k];
      if(HAS_WRITETAP && WG<4)begin
        assign reserved[k]=compute_tail_o[k];
        assign bank_clash[k]=wt_cmd_valid_i[Q] && native_valid;
        assign bank_valid[k]=(wt_cmd_valid_i[Q] || native_valid) && !bank_clash[k] && !denied[k];
        assign bank_inst[k*32+:32]=wt_cmd_valid_i[Q]?wt_cmd_i[Q*32+:32]:
                                   granted_wave?native_inst:execution_issue_instruction[k*32+:32];
      end else begin
        assign reserved[k]=compute_tail_o[k];
        assign bank_clash[k]=0;
        assign bank_valid[k]=native_valid&&!denied[k];
        assign bank_inst[k*32+:32]=granted_wave?native_inst:execution_issue_instruction[k*32+:32];
      end
    end
    for(genvar q=0;q<32;q++)begin:g_wt_foreign
      localparam B=ACTIVE_BANKS-(q/8+1)*8+q%8;
      if(HAS_WRITETAP && B>=0)assign wt_foreign_cmd_o[q]=wave_cmd[B] || execution_issue_valid[B];
      else assign wt_foreign_cmd_o[q]=0;
    end
    assign east_edge_valid_o=ev;assign west_edge_valid_o=wv;
    assign east_edge_data_o=ed;assign west_edge_data_o=wd;
    logic native_busy;
    assign execution_busy_o = native_busy || (|execution_issue_valid) ||
        (|sr_valid) || (|east_edge_valid_i) || (|west_edge_valid_i);
    initial begin
        if (ACTIVE_COLUMNS < 4 || ACTIVE_COLUMNS > 52 || ACTIVE_COLUMNS % 4 != 0)
            $fatal(1, "ACTIVE_COLUMNS must be a multiple of four in [4,52]");
    end
    assign execution_issue_ready = '1;
    always_comb begin
        mem_fault_o = '0;
        mem_fault_o[ACTIVE_BANKS-1:0] = native_bank_fault|denied;
        for (integer b=ACTIVE_BANKS;b<QUEUE_COUNT;b++)
            mem_fault_o[b] = execution_issue_valid[b];
    end
    assign conflict_o = (|bank_clash) || (|srf_collision) || (|internal_collision) ||
        (|(wave_cmd & execution_issue_valid[ACTIVE_BANKS-1:0]));
    lpu_mem_srf_integration #(
        .HAS_WRITETAP(HAS_WRITETAP),.HAS_FU_RETURN(1), .MEM_SLICES(ACTIVE_COLUMNS), .MEM_DEPTH_ROWS(DEPTH_ROWS),.SUPERLANES(T)
    ) u_native_mem (
        .clk_i, .rst_ni,
        .wt_valid_i,.wt_data_i,.wt_target_i,.wt_sample_valid_o,.wt_busy_o,.wt_fault_o,
        .bank_issue_valid_i(bank_valid),
        .bank_issue_i(bank_inst),
        .fu_return_valid_i(west_edge_valid_i[T*32-1:0]),.fu_return_data_i(west_edge_data_i[T*32*64-1:0]),
        .boundary_valid_i({wave_valid,east_edge_valid_i[T*32-1:0]}),
        .boundary_data_i({wave_data,east_edge_data_i[T*32*64-1:0]}),
        .boundary_valid_o({wv,ev}),.boundary_data_o({wd,ed}),
        .state_valid_o(sr_valid), .state_data_o(), .mem_boundary_consume_o(),
        .normal_write_committed_o(normal_write_committed),
        .mem_producer_valid_o(), .mem_producer_data_o(), .mem_producer_direction_o(),
        .mem_producer_stream_o(), .mem_producer_boundary_o(),
        .srf_collision_o(srf_collision), .srf_invalid_consume_o(),
        .mem_internal_collision_o(internal_collision),
        .mem_bank_fault_valid_o(native_bank_fault), .mem_fault_valid_o(), .mem_busy_o(native_busy)
    );
endmodule
