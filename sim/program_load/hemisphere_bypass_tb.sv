`timescale 1ns/1ps
// Present a central word on the exact edge on which a seven-relay SXM word
// exits. Only the source is a driver; both destination frontends are RTL.
module hemisphere_bypass_tb;
  import lpu_program_load_pkg::*;
  bit clk,rst,valid; always #5 clk=!clk;
  logic [3:0] kind; logic [127:0] data;
  wire ready,fire,control_word,last,raw_ready,raw_error,commit,commit_error;
  wire [3:0] dest,strb; wire [7:0] q; wire [16:0] addr; wire [127:0] word_data;
  localparam logic [127:0] S=128'h12, V=128'h34;
  lpu_hemisphere #(.H(0),.DMA_TILES(2),.ACTIVE_MEM_COLUMNS(4),.MEM_DEPTH_ROWS(32),
    .MEM_IMEM_DEPTH(16),.MXM_IMEM_DEPTH(16),.SXM_IMEM_DEPTH(16)) east(
    .clk_i(clk),.rst_ni(rst),.program_reset_i(1'b0),.discard_partial_sums_i(1'b0),
    .execution_run(1'b0),.datapath_enabled_q(1'b0),.schedule_cycle_q('0),
    .endpoint_load_valid_i(valid),.endpoint_load_ready_o(ready),.endpoint_load_target_kind_i(kind),
    .endpoint_load_control_i(PROGRAM_LOAD_WRITE),.endpoint_load_last_i(1'b1),.endpoint_load_queue_id_i('0),
    .endpoint_load_imem_address_i('0),.endpoint_load_strb_i(4'b0111),.endpoint_load_data_i(data),
    .endpoint_commit_valid_o(commit),.endpoint_commit_error_o(commit_error),.endpoint_commit_ready_i(1'b1),
    .raw_sink_ready(raw_ready),.central_fire_o(fire),.central_target_kind_o(dest),.central_data_o(word_data),
    .central_control_o(control_word),.central_strb_o(strb),.central_imem_address_o(addr),
    .central_queue_id_o(q),.central_last_o(last),.dma_req_i(1'b0),
    .mem_active_i('0),.mxm_active_i('0),.vxm_to_mem_east_valid('0),.mem_west_edge_valid_i('0));
  lpu_vxm_subsystem #(.TILES(2),.IMEM_DEPTH(16)) vxm(
    .clk_i(clk),.rst_ni(rst),.program_reset_i(1'b0),.run_i(1'b0),.schedule_cycle_i('0),
    .lut_config_valid_i('0),.lut_config_bank_i('0),.lut_config_input_min_i('0),.lut_config_segment_width_i('0),.lut_write_valid_i('0),.lut_write_bank_i('0),.lut_write_address_i('0),.lut_write_k_i('0),.lut_write_b_i('0),.lut_write_log_i('0),
    .program_valid_i(fire && dest==PROGRAM_TARGET_VXM),.program_ready_o(raw_ready),
    .program_control_i(control_word),.program_destination_i({1'b0,4'd4,q}),.program_address_i(addr),
    .program_data_i(word_data),.program_strb_i(strb),.program_last_i(last),.program_error_o(raw_error),
    .west_from_mem_valid_i('0),.external_east_valid_i('0));
  int writes,acks;
  always @(posedge clk) if(rst) begin
    if(fire)begin
      if(writes==0 && (dest!==PROGRAM_TARGET_SXM_TRANSPOSE || word_data!==S || ready!==0))
        $fatal(1,"tail lost ownership to central word");
      if(writes==1 && (dest!==PROGRAM_TARGET_VXM || word_data!==V || ready!==1))
        $fatal(1,"central word lost or reordered");
      writes++;
    end
    if(commit)begin if(commit_error)$fatal(1,"commit error");acks++;end
    if(raw_error)$fatal(1,"unexpected VXM error");
  end
  initial begin
    repeat(3)@(negedge clk);rst=1;
    valid=1;kind=PROGRAM_TARGET_SXM_TRANSPOSE;data=S;
    do @(posedge clk);while(!ready);
    @(negedge clk);valid=0;
    while(!east.u_relay.tail_valid)@(negedge clk);
    valid=1;kind=PROGRAM_TARGET_VXM;data=V;
    @(posedge clk);if(ready!==0)$fatal(1,"bypass accepted on occupied tail edge");
    @(posedge clk);if(ready!==1)$fatal(1,"free next edge did not accept bypass");
    @(negedge clk);valid=0;
    repeat(4)@(negedge clk);
    if(writes!=2 || acks!=2 || vxm.gen_queue[0].u_frontend.u_imem.u_storage.memory_q[0][95:0]!==V[95:0])
      $fatal(1,"expected two ordered commits and one physical RAW96 write");
    $display("PASS east collision: SXM tail wins, RAW96 is accepted next edge and written once");$finish;
  end
  initial begin repeat(160)@(posedge clk);$fatal(1,"timeout");end
endmodule
