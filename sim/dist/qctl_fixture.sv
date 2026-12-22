// Test wiring only. Instantiate the same two seven-station halves and the
// same reduced coordinator as the product. Expose clocks for scoreboards.
module qctl_fixture #(
	parameter integer POOL_DEPTH = 512,
	parameter integer QUEUE_COUNT = 228,
	parameter integer QUEUE_ENTRY_LIMIT = 16,
	parameter integer CACHE_DEPTH = 4,
	parameter integer EVENT_TOKEN_DEPTH = 8,
	parameter integer SYNC_TOKEN_DEPTH = 8,
	parameter integer READ_LATENCY = 2,
	parameter integer GENERATION_WIDTH = 64,
	parameter integer POOL_ADDRESS_WIDTH = POOL_DEPTH <= 1 ? 1 : $clog2(POOL_DEPTH),
	parameter integer QUEUE_ID_WIDTH = QUEUE_COUNT <= 1 ? 1 : $clog2(QUEUE_COUNT),
	parameter integer ENTRY_INDEX_WIDTH = QUEUE_ENTRY_LIMIT <= 1 ? 1 : $clog2(QUEUE_ENTRY_LIMIT),
	parameter integer ENTRY_COUNT_WIDTH = $clog2(QUEUE_ENTRY_LIMIT + 1)
) (
	input logic clk_i,
	input logic rst_ni,
	input logic clear_i,
	input logic run_i,
	input logic load_mode_i,
	input logic partition_valid_i,
	output logic partition_ready_o,
	input logic [QUEUE_ID_WIDTH-1:0] partition_queue_i,
	input logic [POOL_ADDRESS_WIDTH-1:0] partition_base_i,
	input logic [ENTRY_COUNT_WIDTH-1:0] partition_count_i,
	input logic [GENERATION_WIDTH-1:0] partition_generation_i,
	input logic load_valid_i,
	output logic load_ready_o,
	input logic [POOL_ADDRESS_WIDTH-1:0] load_address_i,
	input logic [lpu_qctl_pkg::QCTL_RECORD_WIDTH-1:0] load_data_i,

	// Each vector lane is owned by the Scheduler with the same logical Queue ID.
	input logic event_valid_i,
	output logic event_ready_o,
	input logic [31:0] event_tag_i,
	input logic [QUEUE_COUNT-1:0] event_mask_i,
	input logic [GENERATION_WIDTH-1:0] event_generation_i,
	input logic event_phase_i,
	output logic receipt_valid_o,
	input logic receipt_ready_i,
	output logic [31:0] receipt_tag_o,
	output logic [GENERATION_WIDTH-1:0] receipt_generation_o,
	output logic [63:0] receipt_cycle_o,
	input logic [QUEUE_COUNT-1:0] sync_valid_i,
	output logic [QUEUE_COUNT-1:0] sync_ready_o,
	output logic [QUEUE_COUNT-1:0] notify_valid_o,
	input logic [QUEUE_COUNT-1:0] notify_ready_i,
	output logic [QUEUE_COUNT-1:0] mem_packet_valid_o,
	output logic [QUEUE_COUNT*lpu_qctl_pkg::QCTL_OPERAND_WIDTH-1:0] mem_packet_ordinal_o,
	input logic [QUEUE_COUNT-1:0] mem_packet_retired_i,

	output logic [QUEUE_COUNT-1:0] queue_active_o,
	output logic [QUEUE_COUNT-1:0] scheduler_enable_o,
	output logic [QUEUE_COUNT*lpu_qctl_pkg::QCTL_CYCLE_WIDTH-1:0] queue_cycle_o,
	output logic [QUEUE_COUNT-1:0] wait_event_blocked_o,
	output logic [QUEUE_COUNT*lpu_qctl_pkg::QCTL_OPERAND_WIDTH-1:0] wait_event_tag_o,
	output logic [QUEUE_COUNT-1:0] primed_o,
	output logic [QUEUE_COUNT-1:0] done_o,
	output logic all_primed_o,
	output logic all_done_o,
	output logic fault_o,
	output logic [7:0] fault_code_o
);
  import lpu_qctl_pkg::*;
  lpu_dma_abi_pkg::qout_t cfg;
  feedback_t fb[2];load_t load;control_t ctl;
  logic [23:0] complete_valid=0,complete_failed=0;
  logic [23:0] reserve_valid=0;
  wire [23:0] credit_ready;
  wire route_idle;
  logic [23:0][7:0] complete_id=0;
  logic [3:0] qwrite=0,qlast=0;
  wire [3:0] wrote;
  logic [3:0][7:0] qid;
  logic [3:0][8:0] qaddr;
  logic [3:0][95:0] qdata;
  logic bind_route=0,bind_barrier=0;
  logic [4:0] producer=0;
  logic [5:0] signal_num=0;
  wire [227:0] fire;
  always_comb begin
    cfg='0;cfg.run=run_i;cfg.load_mode=load_mode_i;cfg.clear_epoch=clear_i;
    cfg.pv=partition_valid_i;cfg.lv=load_valid_i;cfg.queue_id=partition_queue_i;
    cfg.base_idx=partition_base_i;cfg.count=partition_count_i;
    cfg.gen=event_valid_i?event_generation_i:partition_generation_i;
    cfg.word_addr=load_address_i;cfg.word_data=load_data_i;
    cfg.event_v=event_valid_i;cfg.mask=event_mask_i;cfg.tag=event_tag_i;
    cfg.bind_route=bind_route;cfg.bind_barrier=bind_barrier;
    cfg.producer=producer;cfg.signal_num=signal_num;
  end
  lpu_qctl_routes u(.clk_i,.rst_ni,.cfg,.active(queue_active_o),.phase_mode(event_phase_i),
    .receipt_ready(receipt_ready_i),.complete_valid,.complete_failed,.complete_id,.fb,.ctl,.load,
    .reserve_valid,.reserve_id(complete_id),.credit_ready,.route_idle,
    .partition_ready(partition_ready_o),.load_ready(load_ready_o),.event_ready(event_ready_o),
    .receipt_valid(receipt_valid_o),.receipt_generation(receipt_generation_o),
    .receipt_cycle(receipt_cycle_o),.receipt_tag(receipt_tag_o),.primed(all_primed_o),.done(all_done_o),
    .fault(fault_o),.fault_code(fault_code_o),.fault_qid());
  for(genvar h=0;h<2;h++)begin:g_half
    wire [113:0] sync_i,notify_ready,retired,active,ce,primed,done,waiting,sync_ready,notify_v,packet,local_fire;
    wire [113:0][31:0] cycles,wait_tag,ordinal;
    for(genvar a=0;a<114;a++)begin
      localparam int Q=a<104?h*104+a:208+((a-104)/2)*4+h*2+a%2;
      assign {sync_i[a],notify_ready[a],retired[a]}=
        {sync_valid_i[Q],notify_ready_i[Q],mem_packet_retired_i[Q]};
      assign {queue_active_o[Q],primed_o[Q],done_o[Q],wait_event_blocked_o[Q],sync_ready_o[Q],
          notify_valid_o[Q],mem_packet_valid_o[Q],fire[Q],scheduler_enable_o[Q]}=
        {active[a],primed[a],done[a],waiting[a],sync_ready[a],notify_v[a],packet[a],local_fire[a],ce[a]};
      assign wait_event_tag_o[Q*32+:32]=wait_tag[a];
      assign mem_packet_ordinal_o[Q*32+:32]=ordinal[a];
      assign queue_cycle_o[Q*32+:32]=cycles[a];
    end
    lpu_qctl_half #(.H(h)) queues(.clk_i,.rst_ni,.cfg,.ctl,.load,.sync_i,.notify_ready,.retired,
      .active,.ce,.primed,.done,.waiting,.sync_ready,.notify_v,.packet,.fire(local_fire),.cycles,.wait_tag,.ordinal,
      .qwrite(qwrite[2*h+:2]),.qid(qid[2*h+:2]),.qlast(qlast[2*h+:2]),.qaddr(qaddr[2*h+:2]),
      .qdata(qdata[2*h+:2]),.wrote(wrote[2*h+:2]),.fb(fb[h]));
  end
endmodule
