`timescale 1ns/1ps
module mxm_vector_column_tb #(parameter integer BLOCKS=4);
  bit clk=0,rst=0,run=0,cv=0;
  always #5 clk=~clk;
  logic [31:0] cycle=0,n; logic [48:0] native,iw;
  logic ready,iv,fault; logic [3:0] code; logic [31:0] deadline;
  integer seen=0; bit vector_mode,reject_column;
  lpu_mxm_macro_scheduler_core #(.QUEUE_KIND(lpu_mxm_isa_pkg::MXM_QUEUE_LOAD)) dut (
    .clk_i(clk),.rst_ni(rst),.run_i(run),.schedule_cycle_i(cycle),
    .context_valid_i(cv),.context_ready_o(ready),.context_instruction_i(native),
    .context_start_cycle_i(12),.context_inner_count_i(n),.context_inner_interval_i(1),
    .context_inner_stride_i(0),.context_outer_count_i(1),.context_outer_interval_i(1),
    .context_outer_stride_i(0),.context_induction_target_i(reject_column ? 2'd2 : 2'd0),.context_operand_i(13'd0),
    .issue_valid_o(iv),.issue_ready_i(1'b1),.issue_instruction_o(iw),.issue_cycle_o(deadline),
    .fault_o(fault),.fault_code_o(code));
  always @(posedge clk)begin
    if(run)cycle<=cycle+1;
    if(iv && rst)begin
      if(deadline!==12+seen || cycle!==deadline || iw!==49'(vector_mode))
        $fatal(1,"IW mismatch count=%d deadline=%d iw=%h",seen,deadline,iw);
      seen++;
    end
  end
  task automatic check_case(input bit vec,input bit overflow);
    @(negedge clk);rst=0;run=0;cv=0;cycle=0;seen=0;vector_mode=vec;reject_column=overflow;n=BLOCKS*(vec?8:1)+int'(overflow);
    native=49'(vec); // LOAD_MATRIX / LOAD_COLUMN; no column-index field in this ISA
    repeat(3)@(negedge clk);rst=1;cv=1;
    do @(posedge clk);while(!ready);@(negedge clk);cv=0;
    repeat(5)@(negedge clk);
    if(overflow)begin if(!fault || code!==1 || seen!=0)$fatal(1,"removed column-index induction not rejected");end
    else begin run=1;repeat(14+n)@(negedge clk);if(fault || seen!=n)$fatal(1,"missing issue %d/%d",seen,n);end
  endtask
  initial begin check_case(1,0);check_case(1,1);check_case(0,0);check_case(0,1);
    $display("PASS load modes, exact deadlines and rejection of obsolete column induction BLOCKS=%d",BLOCKS);$finish;end
endmodule
