// Independent transpose and rotate program stores feed the same physical stream boundary.
module lpu_sxm_subsystem #(parameter T=4,DEPTH=256)(
 input wire clk,rst_n,program_reset_i,run,datapath_run,input wire [31:0] cycle,input tri0 [1:0] clear_queue_i,
 input wire [1:0] wr,prime,input wire [1:0] last,input wire [1:0][16:0] addr,input wire [1:0][95:0] data,input wire [1:0][3:0] strb,
 output wire [1:0] ready,idle,front_fault,issue,output wire [31:0] ops,
 input wire [32*T-1:0] ev,wv,input wire [2048*T-1:0] ed,wd,
 output wire [32*T-1:0] eo,wo,output wire [2048*T-1:0] de,dw,output wire busy,fault,conflict);
 for(genvar q=0;q<2;q++)begin:g_queue
   lpu_sxm_local_imem_frontend #(.T(T),.ROT(q),.DEPTH(DEPTH)) u_frontend(
     .clk,.rst_n,.program_reset_i(program_reset_i||clear_queue_i[q]),.cycle,.run,.wr(wr[q]),.prime(prime[q]),.last(last[q]),.addr(addr[q]),.data(data[q]),.strb(strb[q]),
     .ready(ready[q]),.idle(idle[q]),.fault(front_fault[q]),.issue(issue[q]),.op(ops[q*16+:16]));
 end
 lpu_sxm_fifo_execution #(.T(T)) u_execution(.clk,.rst_n(rst_n && !program_reset_i),.run(datapath_run),
   .trans(issue[0]),.local_mode(ops[15]),.ts(ops[5:0]),.td(ops[11:6]),.tp(ops[12]),
   .rotate(issue[1]),.rs(ops[16+:6]),.rd(ops[22+:6]),.rp(ops[28]),.shift(ops[29+:$clog2(T)]),
   .busy,.ev,.ed,.eo,.de,.wv,.wd,.wo,.dw,.fault,.conflict);
endmodule
