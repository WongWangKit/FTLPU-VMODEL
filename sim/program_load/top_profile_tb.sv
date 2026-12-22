`timescale 1ns/1ps
// Geometry and bridge routing only. No program, START or forced internal nets.
module top_profile_tb #(parameter int T=2);
  import lpu_pkg::*;
  localparam N=2*T*32;
  logic clk=0, rst_n=0;
  always #5 clk=~clk;
  logic [N-1:0] ev='0;
  logic [N*64-1:0] ed='0;
  lpu_dma_abi_pkg::mc_in_t pins[16];for(genvar p=0;p<16;p++)assign pins[p]='0;
  lpu_top #(.PRODUCT_PROFILE(0),.T(T),.ACTIVE_MEM_COLUMNS(4),.MEM_DEPTH_ROWS(32),
            .PROGRAM_MEM_IMEM_DEPTH(16),.PROGRAM_MXM_IMEM_DEPTH(16)) dut
    (.clk_i(clk),.rst_ni(rst_n),.miu_ctrl_i('0),.d_axi_i(pins),.push_valid_i('0),
     .window_valid_i('0),.phase_start_i(1'b0),.tcm_rvalid_i('0),.i_rvalid_i('0),
     .mem_east_edge_valid_i(ev),.mem_east_edge_data_i(ed),
     .mem_west_edge_valid_i('0),.mem_west_edge_data_i('0));
  `define CL dut
  `define H1 `CL.gen_hemisphere[1].u_half
  initial begin
    if (vector_bytes_for_tiles(20)!=320 || lanes_for_tiles(20)!=16 ||
        2*mem_slices_per_side_for_tiles(20)*GROQ_BANKS_PER_SLICE*
        bank_rows_for_tiles(20)*vector_bytes_for_tiles(20)!=220*1024*1024)
      $fatal(1,"paper geometry");
    if (dut.DMA_VECTOR_BYTES!=8*T || $bits(dut.d_axi_i[0].r.data)!=256 || $size(dut.d_axi_i)!=16 ||
        $size(dut.i_ar_o)!=4 || $bits(dut.peer_rx_valid_i)!=4 ||
        $bits(dut.mem_east_edge_data_i)!=N*64 || dut.PROGRAM_MXMS_PER_HEMISPHERE!=mxms_per_hemisphere(T) ||
        `CL.gen_vxm_execution.u_vxm_subsystem.u_execution.u_control.TILES!=T ||
        `H1.gen_sxm_execution.u_sxm_subsystem.u_execution.T!=T ||
        `H1.gen_mxm[0].g_native.u_execution.u_core.ROWS!=T ||
        `H1.u_mem_subsystem.T!=T) $fatal(1,"top-to-FU geometry");
    repeat(3) @(negedge clk);
    rst_n=1;
    // Use the final stream of the final tile in BOTH hemispheres. This catches
    // a stale four-tile hemisphere stride even if both port declarations fit.
    for(int h=0;h<2;h++) begin
      ev[(h+1)*T*32-1]=1;
      ed[((h+1)*T*32-1)*64+:64]=64'habc000+h;
    end
    #1;
    if (`CL.vxm_to_mem_east_valid !== ev ||
        `CL.gen_hemisphere[0].u_half.u_mem_subsystem.east_edge_data_i[(T*32-1)*64+:64] !== 64'habc000 ||
        `H1.u_mem_subsystem.east_edge_data_i[(T*32-1)*64+:64] !== 64'habc001)
      $fatal(1,"hemisphere routing");
    // Remove the east input before it is sampled; let only the west token
    // enter a real SR column. After deasserting the input, global drain must
    // still wait for its internal traversal, then return without a START.
    ev='0;
    @(negedge clk);
    ev[N-1]=1;
    @(negedge clk); ev='0;
    begin
      int observed;
      observed=0;
      repeat(32) begin
        #1;
        if (|dut.gen_hemisphere[1].u_half.u_mem_subsystem.u_native_mem.state_valid_o) begin
          if(dut.half_busy!==2'b10 || dut.drained!==1'b0)
            $fatal(1,"west SR still holds a token with east idle; early global drain");
          observed++;
        end
        @(negedge clk);
      end
      if(!observed || dut.drained!==1'b1)
        $fatal(1,"west SR was not observed, or failed to drain");
      $display("WEST_TAIL east idle; west internal SR occupied for %0d sampled cycles",observed);
    end
    $display("PASS 4I+16D+4P T=%0d native dimensions, both last-tile SRF inputs, T=20 paper capacity",T);
    $finish;
  end
  `undef H1
  `undef CL
endmodule
