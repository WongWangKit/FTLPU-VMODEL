`timescale 1ns/1ps
module mem_macro_flow_tb;
  bit clk=0,rst=0,v=0,last=0,pop=0;
  always #5 clk=!clk;
  logic [95:0] w,body;
  wire wr,ctx,done,err;
  wire [31:0] op,stamp;wire [12:0] addr;
  int transfers=0,contexts=0;
  lpu_mem_macro_decoder #(.PACKED_MEM_ROW_BITS(10)) dec(
    .clk_i(clk),.rst_ni(rst),.word_valid_i(v),.word_ready_o(wr),.word_i(w),.word_last_i(last),
    .context_valid_o(ctx),.context_ready_i(pop),.context_instruction_o(op),
    .context_start_cycle_o(stamp),.context_address_o(addr),.done_o(done),.fault_o(err));
  always @(posedge clk)if(rst)begin
    if(v && wr)transfers++;
    if(ctx && pop)contexts++;
    if(err)$fatal(1,"unexpected parser fault");
  end
  task automatic word_in(input logic [95:0] d,input bit l);
    v=1;w=d;last=l;do @(posedge clk);while(!wr);@(negedge clk);
  endtask
  initial begin
    body='0;body[3+:32]=11;body[35+:10]=10'h309;
    // Compact singleton READ east stream 4.
    body[50+:6]=6'd4;
    repeat(3)@(negedge clk);rst=1;
    word_in(96'h17,0);word_in(body,0);word_in('1,0);word_in('1,0);
    if(wr || dec.reservoir_bits_q!==288)$fatal(1,"reservoir capacity/ready at 288 bits");
    v=0;wait(ctx);@(negedge clk);w='1;v=1;last=1;
    repeat(9)begin
      if(!ctx || wr || done || transfers!=4 || op!==((32'h309<<15)|(4<<3)) || stamp!==11 || addr!==13'h309)
        $fatal(1,"context or input changed under output backpressure");
      @(negedge clk);
    end
    pop=1;@(negedge clk);
    if(ctx || done || !wr || transfers!=4)$fatal(1,"context retirement confused with image LAST");
    @(negedge clk);
    repeat(6)begin
      if(!done || wr || ctx || transfers!=5 || contexts!=1)$fatal(1,"LAST not terminal");
      @(negedge clk);
    end
    $display("PASS MEM decoder 288-bit reservoir, held context, delayed LAST, no duplicate transfer");$finish;
  end
  initial begin #5000;$fatal(1,"decoder flow timeout");end
endmodule
