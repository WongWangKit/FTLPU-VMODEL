`timescale 1ns/1ps
// Admission at the product command-RAM interface, before starting any DMA.
module vxm_descriptor_tb;
  import lpu_program_load_pkg::*;
  bit clk,rst,reset,v;always #5 clk=!clk;
  logic [3:0] kind;logic [7:0] q;logic [1:0] enc,fmt;
  logic [16:0] base;logic [4:0] pc;wire ready,fault,dma_v;
  wire [5:0] code;
  lpu_program_control_system #(.VXM_IMEM_DEPTH(16)) dut(
    .clk_i(clk),.rst_ni(rst),.program_reset_i(reset),
    .command_write_valid_i(v),.command_write_ready_o(ready),.command_write_address_i(pc),
    .command_write_opcode_i(PROGRAM_LOADER_LOAD_IMEM),.command_write_source_address_i(64'd32),
    .command_write_byte_count_i(32'd24),.command_write_format_i(fmt),.command_write_encoding_mode_i(enc),
    .command_write_imem_base_address_i(base),.command_write_expected_word_count_i(16'd2),
    .command_write_image_first_i(1'b1),.command_write_image_last_i(1'b1),
    .command_write_target_kind_i(kind),.command_write_global_queue_id_i(q),.command_write_jump_address_i('0),
    .load_start_valid_i(1'b0),.program_start_request_i(1'b0),.dependencies_ready_i(1'b0),
    .load_start_command_count_i('0),.endpoint_load_ready_i('0),.endpoint_commit_valid_i('0),.endpoint_commit_error_i('0),
    .endpoint_program_start_ready_i(1'b0),.endpoint_started_i(1'b0),.endpoint_frontends_ready_i(1'b0),
    .endpoint_frontends_idle_i(1'b1),.endpoint_execution_drained_i(1'b1),.endpoint_schedule_cycle_i('0),
    .endpoint_fault_i(1'b0),.endpoint_fault_code_i('0),.dma_rsp_valid_i(1'b0),.dma_cmd_ready_i(1'b0),.dma_cmd_valid_o(dma_v),
    .dma_rsp_error_i(1'b0),.dma_rsp_id_i('0),.dma_rsp_keep_i('0),.dma_rsp_last_i(1'b0),.dma_rsp_data_i('0),
    .defer_peer_refill_i(1'b0),.program_fault_o(fault),.program_fault_code_o(code));
  task automatic fresh;
    @(negedge clk);reset=1;v=0;@(negedge clk);reset=0;pc=0;
    kind=PROGRAM_TARGET_VXM;enc=0;fmt=PROGRAM_FORMAT_96;base=14;
  endtask
  task automatic submit(input int id,input bit reject);
    @(negedge clk);q=8'(id);v=1;@(posedge clk);
    if(ready!==1)$fatal(1,"command not sampled pc=%0d",pc);
    @(negedge clk);v=0;pc++;#1;
    if(fault!==reject || (reject && code!==PROGRAM_FAULT_DESCRIPTOR) || dma_v!==0)
      $fatal(1,"descriptor q=%d kind=%d enc=%d fmt=%d base=%d fault=%b code=%d",q,kind,enc,fmt,base,fault,code);
  endtask
  initial begin
    repeat(3)@(negedge clk);rst=1;fresh();
    for(int i=0;i<8;i++)submit(i,0);
    submit(7,1);fresh();submit(7,0); // New epoch must release queue identity.
    fresh();submit(8,1);fresh();kind=14;submit(0,1);
    fresh();enc=PROGRAM_ENCODING_NATIVE;submit(0,1);
    fresh();fmt=PROGRAM_FORMAT_128;submit(0,1);
    fresh();base=15;submit(0,1);
    $display("PASS VXM descriptor: eight distinct queues, duplicate, reset, invalid kind/queue/encoding/format/extent");$finish;
  end
  initial begin #4000;$fatal(1,"timeout");end
endmodule
