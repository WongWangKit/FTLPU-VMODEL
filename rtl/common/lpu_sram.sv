module lpu_sram #(
	parameter integer DATA_WIDTH = 1,
	parameter integer DEPTH = 16,
	parameter integer ADDRESS_WIDTH = DEPTH <= 1 ? 1 : $clog2(DEPTH)
) (
	input logic clk_i,
	input logic rst_ni,

	// cen_i and wen_i are active high. A write owns the single port for the cycle.
	input logic cen_i,
	input logic wen_i,
	input logic [ADDRESS_WIDTH-1:0] address_i,
	input logic [DATA_WIDTH-1:0] wdata_i,

	// A read produces rvalid_o and rdata_o after the accepting rising edge.
	output logic rvalid_o,
	output logic [DATA_WIDTH-1:0] rdata_o
);
	logic [DATA_WIDTH-1:0] memory_q[0:DEPTH-1];
	logic rvalid_q;
	logic has_read_q;
	logic [DATA_WIDTH-1:0] rdata_q;

	initial begin
		if(DATA_WIDTH < 1 || DEPTH < 1)begin
			$error("DATA_WIDTH and DEPTH must be positive");
		end
	end

	assign rvalid_o = rvalid_q;
	assign rdata_o = has_read_q ? rdata_q : '0;

	// The 1RW port writes when wen_i is high; otherwise it performs a synchronous read.
	// Reset invalidates the observable output, not the RAM cells. Keep the
	// single-port synchronous memory outside the asynchronous reset process.
	always_ff @(posedge clk_i) begin
		if(rst_ni && cen_i)begin
			if(wen_i) memory_q[address_i] <= wdata_i;
			else rdata_q <= memory_q[address_i];
		end
	end
	always_ff @(posedge clk_i or negedge rst_ni) begin
		if(!rst_ni)begin
			rvalid_q <= 1'b0;
			has_read_q <= 1'b0;
		end
		else begin
			rvalid_q <= cen_i && !wen_i;
			if(cen_i && !wen_i) has_read_q <= 1'b1;
		end
	end
endmodule
