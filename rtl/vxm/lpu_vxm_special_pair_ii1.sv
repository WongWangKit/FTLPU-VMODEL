// Isolated FP32 throughput experiment for one Lane at the same physical
// special-function position in two adjacent Tiles. The slice, decoder and
// shared-LUT implementation keep their original interfaces and defaults.
// Two identically programmed single-read copies give each Tile a deterministic
// one-cycle lookup. The second requester of each copy is permanently unused.
// Accepted at edge C, valid at C+7 (eight pipeline stages). No backpressure
// is supported on the output. Configuration is legal only between bursts.
module lpu_vxm_special_pair_ii1 #(
  parameter integer SPECIAL_KIND = lpu_pkg::VXM_SPECIAL_EXP,
  // Turn off for a serial, original-ALU reference in the differential bench.
  parameter bit PIPELINED = 1'b1
) (
  input  logic        clk_i,
  input  logic        rst_ni,
  input  logic [1:0]  valid_i,
  input  logic [5:0]  opcode_i,
  input  logic [63:0] operand_i,
  output logic [1:0]  ready_o,
  output logic [1:0]  valid_o,
  output logic [63:0] result_o,
  input  logic        config_valid_i,
  input  logic [1:0]  config_function_i,
  input  logic [15:0] config_input_min_i,
  input  logic [15:0] config_segment_width_i,
  input  logic        write_valid_i,
  input  logic [1:0]  write_function_i,
  input  logic [5:0]  write_address_i,
  input  logic [15:0] write_k_i,
  input  logic [15:0] write_b_i,
  output logic        collision_o,
  output logic        fault_o
);
  import lpu_pkg::*;

  logic [7:0] accepted_q [0:1];
  logic [1:0] tile_fault, lut_collision;
  logic [63:0] initialized_q [0:2];
  logic [2:0] table_full;
  logic programming, programming_conflict, write_ok;

  assign programming = config_valid_i || write_valid_i;
  assign programming_conflict = programming &&
    ((|valid_i) || (|accepted_q[0]) || (|accepted_q[1]));
  assign write_ok = write_valid_i && !programming_conflict &&
    (write_function_i < 3) &&
    ((write_function_i != 0) || !(|{write_k_i[15:13],write_b_i[15:13]}));
  assign collision_o = programming_conflict || (|lut_collision);
  assign fault_o = collision_o || (|tile_fault);
  for (genvar f = 0; f < 3; f++) begin : g_initialization
    assign table_full[f] = &initialized_q[f];
    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni)
        initialized_q[f] <= '0;
      else if (write_ok && write_function_i == f)
        initialized_q[f][write_address_i] <= 1'b1;
    end
  end

  for (genvar t = 0; t < 2; t++) begin : g_tile
    localparam logic [3:0] TAG = t + 1;
    logic sign, zero, inf, nan, format_valid;
    logic [7:0] exponent;
    logic [22:0] fraction;
    logic [2:0] opcode;
    logic [1:0] function_id;
    logic alu_ready, illegal, lut_fault, sram_fault, legal, available;
    logic [2:0] configured;
    logic [47:0] input_min, segment_width;
    logic lookup;
    logic [1:0] bank;
    logic [5:0] address, request, expected_q, response;
    logic [23:0] tag;
    logic [95:0] k, b;
    logic [15:0] response_k, response_b;
    logic [3:0] response_tag;

    assign opcode = opcode_i[t*3 +: 3];
    assign legal = (SPECIAL_KIND == VXM_SPECIAL_EXP && opcode == VXM_LOCAL_SPECIAL0) ||
      (SPECIAL_KIND == VXM_SPECIAL_RECIP_RSQRT &&
       (opcode == VXM_LOCAL_SPECIAL0 || opcode == VXM_LOCAL_SPECIAL1));
    assign function_id = (SPECIAL_KIND == VXM_SPECIAL_EXP) ? 0 :
      (opcode == VXM_LOCAL_SPECIAL0) ? 1 : 2;
    assign available = configured[function_id] && table_full[function_id];
    assign ready_o[t] = rst_ni && !programming && legal && available && alu_ready;
    assign request = lookup ? (6'b000001 << bank) : 6'b0;

    // The opcode and bank of the next operand can differ from this response.
    // Select by the registered request, never by the live input.
    assign response_k = expected_q[0] ? k[15:0] :
                        expected_q[1] ? k[31:16] : k[47:32];
    assign response_b = expected_q[0] ? b[15:0] :
                        expected_q[1] ? b[31:16] : b[47:32];
    assign response_tag = expected_q[0] ? tag[3:0] :
                          expected_q[1] ? tag[7:4] : tag[11:8];
    assign tile_fault[t] = (valid_i[t] && (!legal || !available)) ||
      illegal || lut_fault || sram_fault || (lookup && bank >= 3) ||
      (response != expected_q) || ((|response) && response_tag != TAG) ||
      (accepted_q[t][7] != valid_o[t]);

    always_ff @(posedge clk_i or negedge rst_ni) begin
      if (!rst_ni) begin
        accepted_q[t] <= '0;
        expected_q <= '0;
      end else begin
        accepted_q[t] <= {accepted_q[t][6:0], valid_i[t] && ready_o[t]};
        expected_q <= request;
      end
    end

    lpu_vxm_float_unpack u_unpack (
      .data_format_i(VXM_FORMAT_FP32), .value_i(operand_i[t*32 +: 32]),
      .format_valid_o(format_valid), .sign_o(sign), .exponent_o(exponent),
      .fraction_o(fraction), .effective_zero_o(zero), .was_subnormal_o(),
      .is_normal_o(), .is_inf_o(inf), .is_nan_o(nan)
    );

    lpu_vxm_special_alu #(
      .SPECIAL_KIND(SPECIAL_KIND), .EXPERIMENTAL_FP32_II1(PIPELINED)
    ) u_special (
      .clk_i, .rst_ni, .valid_i(valid_i[t] && ready_o[t]),
      .data_format_i(VXM_FORMAT_FP32), .opcode_i(opcode),
      .operand_format_valid_i(format_valid), .operand_sign_i(sign),
      .operand_exponent_i(exponent), .operand_fraction_i(fraction),
      .operand_zero_i(zero), .operand_inf_i(inf), .operand_nan_i(nan),
      .lut_configured_i(configured), .lut_input_min_i(input_min),
      .lut_segment_width_i(segment_width),
      .lut_read_valid_o(lookup), .lut_read_bank_o(bank),
      .lut_read_address_o(address), .lut_read_valid_i(|response),
      .lut_read_k_i(response_k), .lut_read_b_i(response_b),
      .ready_o(alu_ready), .valid_o(valid_o[t]),
      .result_o(result_o[t*32 +: 32]), .illegal_opcode_o(illegal),
      .lut_fault_o(lut_fault)
    );

    lpu_vxm_tile_pair_lut #(.LANES(1)) u_replica (
      .clk_i, .rst_ni,
      .config_valid_i(config_valid_i && !programming_conflict),
      .config_function_i, .config_input_min_i, .config_segment_width_i,
      .write_valid_i(write_valid_i && !programming_conflict),
      .write_function_i, .write_address_i, .write_k_i, .write_b_i,
      .request_valid_i(request), .request_address_i({6{address}}),
      .request_stage_i({6{TAG}}), .response_valid_o(response),
      .response_stage_o(tag), .response_k_o(k), .response_b_o(b),
      .configured_o(configured), .input_min_o(input_min),
      .segment_width_o(segment_width), .collision_o(lut_collision[t]),
      .fault_o(sram_fault)
    );
  end
endmodule
