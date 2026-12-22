module lpu_vxm_special_pair_ii1_tb #(parameter integer EXP_MODE = 1);
  import lpu_pkg::*;
  localparam integer KIND = EXP_MODE ? VXM_SPECIAL_EXP : VXM_SPECIAL_RECIP_RSQRT;
  localparam integer N = 32;
  logic clk_i = 0;
  always #5 clk_i = ~clk_i;
  logic rst_ni = 0;
  logic [1:0] valid_i = 0, ready_o, valid_o;
  logic [1:0] ref_valid_i = 0, ref_ready, ref_valid;
  logic [63:0] operand_i, result_o, ref_result;
  logic [5:0] opcode_i;
  logic fault_o, collision_o, ref_fault, ref_collision;
  logic config_valid_i = 0, write_valid_i = 0;
  logic [1:0] config_function_i, write_function_i;
  logic [5:0] write_address_i;
  logic [15:0] config_input_min_i, config_segment_width_i, write_k_i, write_b_i;
  logic [63:0] golden [0:N-1];
  logic [1:0] masks [0:N-1];
  integer accepted, checked, dual_reads, distinct_reads;

  lpu_vxm_special_pair_ii1 #(.SPECIAL_KIND(KIND)) dut (.*);
  lpu_vxm_special_pair_ii1 #(.SPECIAL_KIND(KIND), .PIPELINED(0)) serial (
    .valid_i(ref_valid_i), .ready_o(ref_ready), .valid_o(ref_valid),
    .result_o(ref_result), .fault_o(ref_fault), .collision_o(ref_collision), .*
  );

  // Both Tiles issue the same function, using different table addresses.
  // Inject direct results between normal lookups in both pipelines.
  task automatic vector(input integer i);
    logic [2:0] op;
    begin
      op = (!EXP_MODE && i[0]) ? VXM_LOCAL_SPECIAL1 : VXM_LOCAL_SPECIAL0;
      opcode_i = {2{op}};
      if (EXP_MODE) begin
        operand_i[31:0]  = 32'h3e80_0123 + (i << 17);
        operand_i[63:32] = 32'hbe00_0abc + (i << 18);
      end else begin
        operand_i[31:0]  = 32'h3f80_0000 + (i << 17);
        operand_i[63:32] = 32'h3ffe_0000 - (i << 17);
      end
      case (i)
        4: operand_i[31:0] = 32'h7f80_0000;
        7: operand_i[63:32] = 32'h7fc1_ffff;
        8: operand_i[63:32] = 32'hff80_0000;
        12: operand_i[31:0] = 32'b0;
        21: operand_i[31:0] = 32'h4080_0000;
        25: operand_i[31:0] = 32'hbf80_0000;
        default: ;
      endcase
    end
  endtask

  task automatic tick;
    begin
      @(posedge clk_i);
      #1;
      if ({fault_o, ref_fault, collision_o, ref_collision} !== 0)
        $fatal(1, "Unexpected fault %b at time %t", {fault_o,ref_fault,collision_o,ref_collision}, $time);
      @(negedge clk_i);
    end
  endtask

  initial begin
    accepted = 0;
    checked = 0;
    dual_reads = 0;
    distinct_reads = 0;
    vector(0);
    repeat (3) @(negedge clk_i);
    rst_ni = 1;
    valid_i = 3;
    #1;
    if (fault_o !== 1 || ready_o !== 0) $fatal(1, "Unprogrammed LUT was accepted");
    valid_i = 0;
    tick();
    for (integer f=0; f<3; f++) begin
      config_function_i = f;
      config_valid_i = 1;
      config_input_min_i = (f == 0) ? 16'hb800 : 16'h3c00;
      config_segment_width_i = 16'h2400;
      tick();
      config_valid_i = 0;
      write_function_i = f;
      write_valid_i = 1;
      for (integer a=0; a<64; a++) begin
        write_address_i = a;
        write_k_i = (f == 0) ? 4096 + a : 0;
        write_b_i = (f == 0) ? a : (f == 1) ? 2097152 / (64+a) : 24576;
        tick();
      end
      write_valid_i = 0;
    end

    valid_i = 3;
    opcode_i = 0;
    #1;
    if (fault_o !== 1 || ready_o !== 0) $fatal(1, "Illegal opcode was accepted");
    valid_i = 0;
    // Collect results from unchanged serial special ALUs.
    for (integer i=0; i<N; i++) begin
      vector(i);
      ref_valid_i = 3;
      #1;
      if (ref_ready !== 3) $fatal(1, "Serial reference not ready at %d", i);
      tick();
      ref_valid_i = 0;
      repeat (6) begin
        if (ref_valid !== 0 || ref_ready !== 0) $fatal(1, "Legacy timing changed");
        tick();
      end
      if (ref_valid !== 0) $fatal(1, "Early reference output");
      tick();
      if (ref_valid !== 3 || (^ref_result === 1'bx)) $fatal(1, "Invalid reference result at %d", i);
      golden[i] = ref_result;
    end
    if (EXP_MODE && golden[4][31:0] !== 32'h7f80_0000)
      $fatal(1, "EXP(+inf) mismatch");
    if (!EXP_MODE && golden[0][31:0] !== 32'h3f80_0000)
      $fatal(1, "RECIP(1) mismatch");

    // Drive all 32 cycles, then repeat with independent per-Tile bubbles.
    for (integer pass=0; pass<2; pass++) begin
      for (integer i=0; i<N+8; i++) begin
        vector(i%N);
        if (i<N) begin
          masks[i] = pass == 0 ? 2'b11 : (i*3)%4;
          valid_i = masks[i];
        end else
          valid_i = 0;
        #1;
        if (ready_o !== 3) $fatal(1, "II1 stall %0d", i);
        accepted += int'(valid_i[0]) + int'(valid_i[1]);
        tick();
        if (dut.g_tile[0].lookup && dut.g_tile[1].lookup &&
            dut.g_tile[0].bank == dut.g_tile[1].bank) begin
          dual_reads++;
          if (dut.g_tile[0].address != dut.g_tile[1].address) distinct_reads++;
        end
        if (i<7 || i>=N+7) begin
          if (valid_o !== 0) $fatal(1, "Unexpected pipeline output at %d", i);
        end else begin
          if (valid_o !== masks[i-7]) $fatal(1, "Wrong latency at %d", i);
          for (integer t=0; t<2; t++) begin
            if (valid_o[t]) begin
              if (result_o[t*32 +: 32] !== golden[i-7][t*32 +: 32])
                $fatal(1, "Mismatch index=%d Tile=%d got=%h expected=%h",
                       i-7,t,result_o[t*32 +: 32],golden[i-7][t*32 +: 32]);
              checked++;
            end
          end
        end
      end
    end
    if (checked != 96 || accepted != checked || distinct_reads < 16)
      $fatal(1, "Insufficient coverage %d %d %d", accepted, checked, distinct_reads);

    // A write while both requests are in flight is refused, not deferred.
    vector(0);
    valid_i = 3;
    tick();
    valid_i = 0;
    write_valid_i = 1;
    write_function_i = EXP_MODE ? 0 : 1;
    write_address_i = dut.g_tile[0].address;
    write_b_i = 1;
    write_k_i = 1;
    #1;
    if (collision_o !== 1 || fault_o !== 1 || ready_o !== 0)
      $fatal(1, "Expected programming conflict");
    @(negedge clk_i);
    write_valid_i = 0;
    repeat (6) tick();
    if (valid_o !== 3 || result_o !== golden[0]) $fatal(1, "In-flight row corrupted");
    valid_i = 3;
    tick();
    valid_i = 0;
    repeat (7) tick();
    if (valid_o !== 3 || result_o !== golden[0]) $fatal(1, "Table overwritten during burst");
    valid_i = 3;
    repeat (4) tick();
    valid_i = 0;
    rst_ni = 0;
    tick();
    rst_ni = 1;
    repeat (9) begin
      tick();
      if (valid_o !== 0 || ready_o !== 0) $fatal(1, "Reset failed to flush");
    end
    $display("PASS II1 EXP_MODE=%0d checked=%0d simultaneous=%0d distinct=%0d",
             EXP_MODE, checked, dual_reads, distinct_reads);
    $finish;
  end
endmodule

module lpu_vxm_special_pair_ii1_tb_exp;
  lpu_vxm_special_pair_ii1_tb #(.EXP_MODE(1)) bench();
endmodule

module lpu_vxm_special_pair_ii1_tb_recip;
  lpu_vxm_special_pair_ii1_tb #(.EXP_MODE(0)) bench();
endmodule
