// One live descriptor. On its final issue edge the next FIFO head can replace it.
module lpu_sxm_macro_scheduler(
 input wire clk,rst_n,run,input wire [31:0] cycle,
 input wire context_valid_i,output wire context_ready_o,input wire [175:0] context_i,
 output wire issue_valid_o,output wire [15:0] issue_op_o,output wire [31:0] issue_cycle_o,
 output wire first_refill_safe_o,output wire active_o,output logic fault_o);
 logic active;
 logic [31:0] due,outer_base,inner_left,inner_count,outer_left,inner_step,outer_step;
 logic [15:0] op;
 assign active_o=active;
 assign issue_valid_o=active && run && !fault_o && cycle==due;
 assign issue_op_o=op;assign issue_cycle_o=due;
 wire final_issue=issue_valid_o && inner_left==1 && outer_left==1;
 assign context_ready_o=!fault_o && (!active || final_issue);
 // Strictly disjoint intervals are checked before the decoder offers a descriptor.
 // A waiting successor transfers on the last issue edge, including adjacent cycles.
 assign first_refill_safe_o=active && context_valid_i && !fault_o && context_i[175:144]>due;
 always_ff @(posedge clk or negedge rst_n)
   if(!rst_n)begin active<=0;fault_o<=0;due<=0;outer_base<=0;op<=0;
     inner_count<=0;inner_left<=0;outer_left<=0;inner_step<=0;outer_step<=0;end
   else if(context_valid_i && context_ready_o)begin
     {due,inner_count,inner_step,outer_left,outer_step,op}<=context_i;
     outer_base<=context_i[175:144];inner_left<=context_i[143:112];active<=1;
   end else if(active && run)begin
     if(cycle>due)fault_o<=1;
     else if(issue_valid_o)begin
       if(inner_left>1)begin due<=due+inner_step;inner_left<=inner_left-1'b1;end
       else if(outer_left>1)begin outer_base<=outer_base+outer_step;due<=outer_base+outer_step;
         inner_left<=inner_count;outer_left<=outer_left-1'b1;end
       else active<=0;
     end
   end
endmodule
