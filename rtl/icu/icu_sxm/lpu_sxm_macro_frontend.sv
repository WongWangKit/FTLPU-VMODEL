module lpu_sxm_macro_frontend #(parameter T=4,ROT=0,WORD_FIFO_DEPTH=4,CONTEXT_FIFO_DEPTH=4)(
 input wire clk,rst_n,priming,run,input wire [31:0] cycle,
 input wire word_valid,input wire [95:0] word_data,input wire word_last,output wire word_ready,
 output wire issue,output wire [15:0] op,output wire [31:0] issue_cycle,
 output wire prime_ready_o,decoder_done_o,idle,fault);
 wire wv,wr,wl;wire [95:0] wd;wire dv,dr,cv,cr,df,sf,pf,active,safe;
 wire [175:0] desc,head;
 wire [$clog2(CONTEXT_FIFO_DEPTH+1)-1:0] level;
 lpu_fifo #(.DATA_WIDTH(97),.DEPTH(WORD_FIFO_DEPTH)) u_word_fifo(.clk_i(clk),.rst_ni(rst_n),
   .enqueue_valid_i(word_valid),.enqueue_ready_o(word_ready),.enqueue_data_i({word_last,word_data}),
   .dequeue_valid_o(wv),.dequeue_ready_i(wr),.dequeue_data_o({wl,wd}),.level_o());
 lpu_sxm_macro_decoder #(.T(T),.ROT(ROT)) u_decoder(.clk,.rst_n,
   .word_valid_i(wv),.word_ready_o(wr),.word_i(wd),.word_last_i(wl),
   .context_valid_o(dv),.context_ready_i(dr),.context_o(desc),.done_o(decoder_done_o),.fault_o(df));
 lpu_fifo #(.DATA_WIDTH(176),.DEPTH(CONTEXT_FIFO_DEPTH)) u_context_fifo(.clk_i(clk),.rst_ni(rst_n),
   .enqueue_valid_i(dv),.enqueue_ready_o(dr),.enqueue_data_i(desc),
   .dequeue_valid_o(cv),.dequeue_ready_i(cr),.dequeue_data_o(head),.level_o(level));
 lpu_sxm_macro_scheduler u_scheduler(.clk,.rst_n,.run(run && !fault),.cycle,
   .context_valid_i(cv),.context_ready_o(cr),.context_i(head),.issue_valid_o(issue),
   .issue_op_o(op),.issue_cycle_o(issue_cycle),.first_refill_safe_o(safe),.active_o(active),.fault_o(sf));
 wire drained=decoder_done_o && !dv && !wv;
 wire blocked=level==CONTEXT_FIFO_DEPTH && dv && !dr;
 lpu_program_prime_window u_prime(.clk_i(clk),.rst_ni(rst_n),.prime_i(priming),
   .decoder_drained_i(drained),.context_fire_i(dv && dr),.context_cycle_i(desc[175:144]),
   .scheduler_ready_i(active || (drained && !cv)),.scheduler_blocked_i(blocked),
   .stream_prefix_i(safe),.tail_o(),.ready_o(prime_ready_o),.fault_o(pf));
 assign fault=df||sf||pf;
 assign idle=drained && !cv && !active;
endmodule
