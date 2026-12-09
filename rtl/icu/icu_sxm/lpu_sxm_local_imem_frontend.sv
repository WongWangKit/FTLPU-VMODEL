module lpu_sxm_local_imem_frontend #(parameter T=4,ROT=0,DEPTH=256,localparam AW=DEPTH<=1?1:$clog2(DEPTH),CW=$clog2(DEPTH+1))(
 input wire clk,rst_n,program_reset_i,wr,prime,run,last,input wire [16:0] addr,
 input wire [3:0] strb,input wire [95:0] data,input wire [31:0] cycle,
 output wire issue,ready,idle,output wire [15:0] op,output wire fault);
 wire nrst=rst_n && !program_reset_i;
 logic [AW-1:0] base;
 logic [CW-1:0] count;
 logic sealed,primed,error;
 wire bad_write=sealed || primed || prime || run || addr>=DEPTH || strb!=7 ||
   (count!=0 && {1'b0,addr}!=18'(base)+18'(count));
 wire start=prime && !primed && sealed && !wr && !run && !error;
 always_ff @(posedge clk or negedge nrst)
   if(!nrst)begin count<=0;sealed<=0;primed<=0;error<=0;base<=0;end
   else begin
     if((wr && bad_write) || (prime && !start))error<=1;
     if(wr && !bad_write)begin if(count==0)base<=addr[AW-1:0];count<=count+1'b1;sealed<=last;end
     if(start)primed<=1;
   end
 wire req,req_ready,req_last,rv,rr,rl,wv,ww,wl,ff,mf,mr,mi;
 wire [AW-1:0] ra;wire [95:0] rd,wd;
 lpu_sxm_local_imem #(.DEPTH(DEPTH)) u_imem(.clk,.rst_n(nrst),.wr(wr && !bad_write && !error),
   .waddr(addr[AW-1:0]),.wdata(data),.req,.req_ready,.raddr(ra),.req_last,.valid(rv),.ready(rr),.data(rd),.last(rl));
 lpu_sxm_imem_fetch #(.DEPTH(DEPTH)) u_fetch(.clk,.rst_n(nrst),.start,.base,.count,.req,.req_ready,
   .addr(ra),.last(req_last),.rsp_valid(rv),.rsp_ready(rr),.rsp_data(rd),.rsp_last(rl),
   .word_valid(wv),.word_ready(ww),.word_data(wd),.word_last(wl),.fault(ff));
 lpu_sxm_macro_frontend #(.T(T),.ROT(ROT)) u_macro(.clk,.rst_n(nrst),.priming(primed && !run),
   .run(run && !error && !ff),.cycle,.word_valid(wv),.word_ready(ww),.word_data(wd),.word_last(wl),
   .issue,.op,.issue_cycle(),.prime_ready_o(mr),.decoder_done_o(),.idle(mi),.fault(mf));
 assign fault=error||mf||ff;
 assign ready=!fault && (count==0 || mr);
 assign idle=count==0 || mi;
endmodule
