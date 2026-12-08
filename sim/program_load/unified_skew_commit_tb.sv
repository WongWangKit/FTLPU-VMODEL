`timescale 1ns/1ps
// Broadcast scope at the Loader/hemisphere boundary. Only the west channel is
// delayed, then its strobe is corrupted in the negative attempt. Both SRAM
// write strobes and both commit returns come from the production hemispheres.
module unified_skew_commit_tb;
 import lpu_program_load_pkg::*;
 bit clk,rst,abort,cv,sv,rv,allow,bad;always #5 clk=!clk;
 logic [4:0] pc;logic [2:0] opcode;
 wire cr,sr,req,rr,done,start,lf,ff;wire [63:0] addr;wire [31:0] len,generated,committed;
 wire [7:0] id;logic [7:0] rid;
 wire [1:0] v,r,ctl,last,ack,accept,err;wire [255:0] data;wire [7:0] strb,kind;
 wire [15:0] idx;wire [33:0] dest;
 lpu_program_load_subsystem loader(.clk_i(clk),.rst_ni(rst),.abort_i(abort),
 .command_write_valid_i(cv),.command_write_ready_o(cr),.command_write_address_i(pc),.command_write_opcode_i(opcode),
 .command_write_source_address_i(64'h8020),.command_write_byte_count_i(32'd12),
 .command_write_hemisphere_i(PROGRAM_HEMISPHERE_BOTH),.command_write_target_kind_i(PROGRAM_TARGET_MEM),
 .command_write_queue_id_i(8'd0),.command_write_format_i(PROGRAM_FORMAT_96),.command_write_imem_base_address_i(17'd3),
 .command_write_image_first_i(1'b1),.command_write_image_last_i(1'b1),.command_write_expected_word_count_i(16'd1),
 .command_write_jump_address_i(5'd0),.start_valid_i(sv),.start_ready_o(sr),.start_command_count_i(6'd3),
 .dma_cmd_valid_o(req),.dma_cmd_ready_i(1'b1),.dma_cmd_address_o(addr),.dma_cmd_length_o(len),.dma_cmd_id_o(id),
 .dma_rsp_valid_i(rv),.dma_rsp_ready_o(rr),.dma_rsp_data_i(256'h15),.dma_rsp_keep_i(32'hfff),.dma_rsp_last_i(1'b1),.dma_rsp_id_i(rid),.dma_rsp_error_i(1'b0),
 .west_load_valid_o(v[1]),.west_load_ready_i(r[1]&&allow),.west_load_control_o(ctl[1]),.west_load_data_o(data[255:128]),
 .west_load_strb_o(strb[7:4]),.west_load_target_kind_o(kind[7:4]),.west_load_queue_id_o(idx[15:8]),.west_load_imem_address_o(dest[33:17]),.west_load_last_o(last[1]),
 .east_load_valid_o(v[0]),.east_load_ready_i(r[0]),.east_load_control_o(ctl[0]),.east_load_data_o(data[127:0]),
 .east_load_strb_o(strb[3:0]),.east_load_target_kind_o(kind[3:0]),.east_load_queue_id_o(idx[7:0]),.east_load_imem_address_o(dest[16:0]),.east_load_last_o(last[0]),
 .east_commit_valid_i(ack[0]),.east_commit_ready_o(accept[0]),.east_commit_error_i(err[0]),
 .west_commit_valid_i(ack[1]),.west_commit_ready_o(accept[1]),.west_commit_error_i(err[1]),
 .weight_load_done_i(1'b1),.all_frontends_ready_i(1'b0),.instruction_load_done_o(done),.program_start_o(start),
 .generated_word_count_o(generated),.committed_word_count_o(committed),.error_o(lf));
 wire [1:0] half_fe_fault, half_route_error, half_relay_fault, half_mem_error;
 wire [6:0] physical_writes[2];
 for(genvar h=0;h<2;h++) begin : gen_hemisphere
   lpu_hemisphere #(.H(h),.MEM_DEPTH_ROWS(lpu_pkg::bank_rows_for_tiles(4)),
     .MEM_IMEM_DEPTH(lpu_pkg::dma_mixed_mem_imem_depth(32)),.MXM_IMEM_DEPTH(lpu_pkg::dma_mixed_mxm_imem_depth(32))) u_half(
     .clk_i(clk),.rst_ni(rst),.program_reset_i(abort),.discard_partial_sums_i(1'b0),
     .execution_run(1'b0),.datapath_enabled_q(1'b0),.schedule_cycle_q('0),
     .dma_req_i(1'b0),.dma_write_i(1'b0),.dma_bank_i('0),.dma_stream_i('0),.dma_row_i('0),.dma_wdata_i('0),
     .endpoint_load_valid_i(v[h] && (h==0 || allow)),.endpoint_load_ready_o(r[h]),.endpoint_load_control_i(ctl[h]),
     .endpoint_load_data_i(data[128*h+:128]),.endpoint_load_strb_i(h==1 && bad ? 4'b1011 : strb[4*h+:4]),
     .endpoint_load_target_kind_i(kind[4*h+:4]),.endpoint_load_queue_id_i(idx[8*h+:8]),
     .endpoint_load_imem_address_i(dest[17*h+:17]),.endpoint_load_last_i(last[h]),
     .endpoint_commit_valid_o(ack[h]),.endpoint_commit_ready_i(accept[h]),.endpoint_commit_error_o(err[h]),
     .mem_active_i('0),.mem_enable_i('0),.mem_cycle_i('0),.mxm_active_i('0),.mxm_enable_i('0),.mxm_cycle_i('0),
     .raw_sink_ready(1'b0),.vxm_to_mem_east_valid('0),.mem_west_edge_valid_i('0),
     .half_frontend_fault_o(half_fe_fault[h]),.half_route_error_o(half_route_error[h]),
     .half_relay_fault_o(half_relay_fault[h]),.half_mem_program_error_o(half_mem_error[h]));
   assign physical_writes[h]=u_half.phys;
 end
 lpu_execution_control control(.clk_i(clk),.rst_ni(rst),.program_reset_i(abort),.program_start_i(1'b0),
     .half_frontend_fault(half_fe_fault),.half_route_error,.half_relay_fault,.half_mem_program_error(half_mem_error),
     .raw_fault(1'b0),.compat_fault(1'b0),.qctl_fault_o(1'b0),.frontend_fault_o(ff));
 int writes[2],acks[2],requests,edge_no;
 always @(posedge clk) if(rst && !abort)begin
  edge_no++;
  if(req)begin if(addr!=64'h8020 || len!=12)$fatal(1,"bad packet");requests++;rid=id;end
  for(int h=0;h<2;h++)begin
   if(|physical_writes[h])begin writes[h]+=physical_writes[h];$display("COMMIT_TRACE edge=%0d h=%0d phys=%0d",edge_no,h,physical_writes[h]);end
   if(ack[h]&&accept[h])begin if(err[h])$fatal(1,"unexpected completion");acks[h]++;$display("COMMIT_TRACE edge=%0d h=%0d ack",edge_no,h);end
  end
  if(start || lf || (!$isunknown(done) && done && (ff || !allow)))$fatal(1,"early success or Loader fault");
 end
 task automatic cmd(input int n,input logic [2:0] op);
  pc=n;opcode=op;cv=1;do @(posedge clk);while(!cr);@(negedge clk);cv=0;
 endtask
 initial begin
  repeat(3)@(negedge clk);rst=1;
  for(int test=0;test<2;test++)begin
   bad=(test==0);allow=0;requests=0;for(int h=0;h<2;h++)begin writes[h]=0;acks[h]=0;end
   cmd(0,PROGRAM_LOADER_LOAD_IMEM);cmd(1,PROGRAM_LOADER_WAIT_DMA);cmd(2,PROGRAM_LOADER_END);
   sv=1;do @(posedge clk);while(!sr);@(negedge clk);sv=0;wait(requests==1);@(negedge clk);
   rv=1;do @(posedge clk);while(!rr);@(negedge clk);rv=0;
   wait(committed==1);repeat(7)@(negedge clk);
   if(!v[1] || writes[0]!=1 || acks[0]!=1 || writes[1]!=0 || acks[1]!=0 || done || ff)$fatal(1,"skew identity");
   allow=1;
   if(bad)begin wait(ff);repeat(10)@(negedge clk);
    if(!ff || generated!=1 || committed!=1 || writes[1] || acks[1] || done)$fatal(1,"failed half counted as committed");
    $display("COMMIT_TRACE edge=%0d west leaf fault, east retained; reset and reload",edge_no);
    abort=1;repeat(3)@(negedge clk);abort=0;@(negedge clk);
    if(ff || done || committed || generated)$fatal(1,"old fault/commit after reload");
   end else begin wait(done);@(negedge clk);
    if(ff || generated!=1 || committed!=2 || writes[0]!=1 || writes[1]!=1 || acks[0]!=1 || acks[1]!=1 || requests!=1)$fatal(1,"reloaded broadcast conservation");
   end
  end
  $display("PASS skew commit: east physical write and ACK precede delayed west leaf rejection; reload 1 DDR packet -> 2 physical writes -> 2 real ACKs");$finish;
 end
 initial begin repeat(550)@(posedge clk);$fatal(1,"timeout req=%0d commits=%0d ff=%b",requests,committed,ff);end
endmodule
