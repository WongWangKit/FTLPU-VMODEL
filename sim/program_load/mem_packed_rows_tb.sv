`timescale 1ns/1ps
// Independent LSB-first producer. Exercise the actual word FIFO, parser,
// context FIFO, PRIME and scheduler at both supported width limits and LPU16.
module mem_packed_row_probe #(parameter int W=10)(input logic clk,output bit passed);
  localparam int LAST_ROW=(1<<W)-1;
  bit rst,run,prime,v,last;
  logic [95:0] wordv;
  wire wr,done,ready,err,issued;
  wire [4:0] code;
  wire [lpu_pkg::MEM_INSTRUCTION_WIDTH-1:0] op;
  wire [31:0] due;
  int cy,seen,base;
  lpu_mem_macro_frontend #(.PACKED_MEM_ROW_BITS(W)) dut(
    .clk_i(clk),.rst_ni(rst),.run_i(run),.prime_i(prime),.schedule_cycle_i(cy),
    .fetch_word_valid_i(v),.fetch_word_ready_o(wr),.fetch_word_i(wordv),.fetch_word_last_i(last),
    .mem_issue_valid_o(issued),.mem_issue_ready_i(1'b1),.mem_issue_instruction_o(op),.mem_issue_cycle_o(due),
    .decoder_done_o(done),.prime_ready_o(ready),.fault_o(err),.fault_code_o(code));
  always @(posedge clk) if(rst && issued)begin
    if(!run || seen>1 || due!==20+10*seen || cy!=due || op!==((base+seen)<<15))
      $fatal(1,"W%0d invalid issue %h local=%d deadline=%d count=%d",W,op,cy,due,seen);
    seen++;
  end
  always @(posedge clk) if(rst && run && err)
    $fatal(1,"W%0d unexpected execution fault=%d at cycle=%d",W,code,cy);
  task automatic fresh;
    rst=0;prime=0;run=0;v=0;cy=0;seen=0;
    repeat(3)@(negedge clk);rst=1;prime=1;
  endtask
  task automatic put(input logic [95:0] w,input bit l);
    wordv=w;last=l;v=1;
    do @(posedge clk);while(!wr);@(negedge clk);v=0;
  endtask
  task automatic check_fault(input int expected);
    wait(err); repeat(4)begin @(negedge clk);
      if(!err || code!==5'(expected) || seen || ready || issued)$fatal(1,"W%0d expected fault=%d got=%d",W,expected,code);
    end
  endtask
  task automatic no_early_done;
    repeat(12)begin @(negedge clk);
      if(done || ready || err || seen)$fatal(1,"W%0d released before word_last",W);
    end
  endtask
  task automatic padding;
    repeat(8)put(96'hffffffff_ffffffff_ffffffff,0);
    no_early_done();put(96'hdeadbeef,1);
  endtask
  task automatic empty(input logic [95:0] header,input bit single_word);
    fresh();put(header,single_word);if(!single_word)padding();
    wait(ready);repeat(8)begin @(negedge clk);
      if(!done || !ready || err || seen || dut.u_decoder.word_ready_o)
        $fatal(1,"W%0d empty image terminal handshake",W);
    end
  endtask
  // Two single-issue contexts; second uses dictionary entry 0 (+10 cycles, signed delta).
  task automatic delta(input int row,input int step,input bit padded,input bit bad);
    logic [191:0] bits;int pos;
    fresh();base=row;bits=0;bits[2:0]=1;bits[3+:22]=10;bits[25+:14]=14'(step);
    bits[39+:32]=20;bits[71+:W]=W'(row);pos=71+W;
    bits[pos]=1;bits[pos+1+:16]=1;pos+=17+11+1;
    put(96'h27,0);
    for(int j=0;j<(pos+95)/96;j++)put(bits[j*96+:96],!padded && (j+1)==(pos+95)/96);
    if(bad)check_fault(8);
    else begin
      if(padded)padding();wait(ready);@(negedge clk);prime=0;run=1;
      for(int k=0;k<32;k++)begin cy=k;@(negedge clk);end
      // Let run=0 reach the timebase checker. Read terminal status on its
      // sampling edge, not in the delta in which the TB removes RUN.
      run=0;@(posedge clk);
      if(seen!=2 || err || !done)$fatal(1,"W%0d final context seen=%d fault=%b/%d done=%b",W,seen,err,code,done);
    end
  endtask
  initial begin
    logic [95:0] bits;int pos;
    empty(96'h15,1);empty(96'h15,0);empty(96'h7,1);empty(96'h7,0);
    fresh();put(96'h17,1);check_fault(3); // enabled, promised body is absent
    fresh();put(96'h14,1);check_fault(1); // disabled does not mask invalid control
    fresh();put((96'd1<<28)|96'h7,1);check_fault(2);
    delta(LAST_ROW-1,1,1,0);delta(LAST_ROW,1,0,1);delta(0,-1,0,1);
    // Within one context: an initially legal row must not wrap on its second issue.
    fresh();bits='0;bits[3+:32]=20;bits[35+:W]=W'(LAST_ROW);pos=35+W+1;
    bits[pos+:11]=11'd2;pos+=11;bits[pos+:29]=(29'd1<<19)|1;
    put(96'h17,0);put(bits,1);check_fault(20);
    passed=1;
  end
endmodule
module mem_packed_rows_tb;
  bit clk;always #5 clk=!clk;wire [2:0] ok;
  mem_packed_row_probe #(.W(1))  w1(clk,ok[0]);
  mem_packed_row_probe #(.W(10)) w10(clk,ok[1]);
  mem_packed_row_probe #(.W(13)) w13(clk,ok[2]);
  initial begin wait(&ok);$display("PASS MEM W=1/10/13: queue controls, LAST, PRIME, signed delta and affine bounds");$finish;end
  initial begin repeat(5000)@(posedge clk);$fatal(1,"timeout: width completion mask %b",ok);end
endmodule
