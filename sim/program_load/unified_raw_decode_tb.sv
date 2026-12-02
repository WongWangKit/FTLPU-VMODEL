`timescale 1ns/1ps
module unified_raw_decode_tb;
 logic [95:0] word[2];wire [6:0] local_code[2];wire [3:0] phase[2];wire [1:0] legal,supported;
 for(genvar q=0;q<2;q++)begin:g
 lpu_vxm_sequential_decoder #(.QUEUE_ID(q)) dec(.word_i(word[q]),.legal_o(legal[q]),.supported_o(supported[q]),.local_o(local_code[q]),.repeat_phase_o(phase[q]));
 end
 initial begin
 for(int i=0;i<3;i++)begin
 word[0]='x;word[1]='x;#10;
 word[0]=96'h243910;word[1]=96'h24b200;#10;
 $display("DECODE raw=%h/%h native=%h/%h phase=%h/%h legal=%b support=%b",word[0],word[1],local_code[0],local_code[1],phase[0],phase[1],legal,supported);
 if({local_code[0],local_code[1],phase[0],phase[1],legal,supported}!=={7'd4,7'd0,4'd1,4'd9,2'b11,2'b11})$fatal(1,"raw decode");
 end $display("PASS pure VXM decoder from uninitialized FIFO heads");$finish;
 end
endmodule
