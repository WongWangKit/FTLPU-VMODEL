// Product transport: lpu peer subsystem.
`timescale 1ns/1ps
module lpu_peer_subsystem #(
    parameter bit RING_ONLY=1,
    parameter bit ENABLE_PEER = 1'b0,
    parameter integer T = 4,
    parameter integer W = 256,
    parameter integer NATIVE_MEM_ROWS = 8192,
    parameter integer ACTIVE_MEM_COLUMNS = 52
) (
    input wire clk_i,
    input wire rst_ni,
    input wire peer_rx_valid_i,
    input wire [W-1:0] peer_rx_data_i,
    input wire peer_tx_ready_i,
    input wire [W-1:0] mem_q,
    input wire permit,
    input wire [6:0] peer_bank_i,
    input wire [14:0] peer_row_i,
    input wire peer_cmd_valid_i,
    input wire peer_send_i,
    input wire peer_hem_i,
    input wire [2:0] peer_lane_i,
    input wire [4:0] peer_sr_i,
    input wire peer_result_ready_i,
    input wire peer_ready,
    input wire peer_return,
    input wire native_err,
    output logic peer_busy_o,
    output logic peer_tx_valid_o,
    output logic [W-1:0] peer_tx_data_o,
    output logic peer_rx_ready_o,
    output logic peer_rx_credit_o,
    output logic peer_cmd_ready_o,
    output logic peer_result_o,
    output logic peer_error_o,
    output logic [2:0] peer_result_lane_o,
    output logic [4:0] peer_result_sr_o,
    output logic peer_req,
    output logic peer_write,
    output logic peer_hem,
    output logic [6:0] peer_bank,
    output logic [14:0] peer_row,
    output logic [W-1:0] peer_payload
);
    if(!RING_ONLY)initial $fatal(1,"Only the MIU P-ring is supported");
    if(ENABLE_PEER) begin : g_peer
      if(T!=2 && T!=4) initial $fatal(1,"decoded Peer validated geometry is T=2 or T=4");
      lpu_peer_native_port #(.W(W)) u_peer(.clk_i,.rst_ni,.permit_i(permit),
        .layout_ok_i(peer_bank_i<2*ACTIVE_MEM_COLUMNS && peer_row_i<NATIVE_MEM_ROWS),
        .abort_i(1'b0),
        .cmd_valid_i(peer_cmd_valid_i),.send_i(peer_send_i),.hem_i(peer_hem_i),
        .bank_i(peer_bank_i),.row_i(peer_row_i),.lane_i(peer_lane_i),.sr_i(peer_sr_i),
        .ready_o(peer_cmd_ready_o),.busy_o(peer_busy_o),.result_o(peer_result_o),
        .error_o(peer_error_o),.ack_i(peer_result_ready_i),.lane_o(peer_result_lane_o),.sr_o(peer_result_sr_o),
        .rx_valid_i(peer_rx_valid_i),.rx_data_i(peer_rx_data_i),.rx_ready_o(peer_rx_ready_o),
        .rx_credit_o(peer_rx_credit_o),.tx_valid_o(peer_tx_valid_o),.tx_data_o(peer_tx_data_o),.tx_ready_i(peer_tx_ready_i),
        .req_o(peer_req),.write_o(peer_write),.hem_o(peer_hem),.bank_o(peer_bank),.row_o(peer_row),
        .payload_o(peer_payload),.ready_i(peer_ready),.ret_i(peer_return),.err_i(peer_return && native_err),.data_i(mem_q));
    end else begin : g_no_peer
      assign {peer_busy_o,peer_cmd_ready_o,peer_result_o,peer_error_o,peer_result_lane_o,
        peer_result_sr_o,peer_rx_ready_o,peer_rx_credit_o,peer_tx_valid_o,peer_tx_data_o,
        peer_req,peer_write,peer_hem,peer_bank,peer_row,peer_payload}='0;
    end
endmodule
