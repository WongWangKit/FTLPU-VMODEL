`timescale 1ns/1ps
module bparallel_load_tb import lpu_program_load_pkg::*,lpu_miu_cfg_pkg::*; #(parameter int M=6);
  localparam NI=ni(M),IL=NI/2,NW=181;
  bit clk,rst,clear;always #1 clk=!clk;
  logic [NI-1:0] cv,bad,take,done,fail,av,ar,rv,rr,v,ready,empty,rf,outer_v,vx_v_pad;
  logic [NI-1:0][63:0] signals;
  i_desc_t cmd[NI];rd_req_t a[NI];rd_rsp_t r[NI];
  ack_t [NI-1:0][8:0] ack;
  record_t [NI-1:0] rec,outer;record_t [NI*7-1:0] region;record_t [IL-1:0] vx;
  wire [IL-1:0] vxv;wire [207:0] bv;logic [207:0] br;
  wire [31:0] backlog;wire waiting,complete,quiet;fault_t first;
  logic [NI-1:0] serving;logic [NI-1:0][63:0] pos;logic [NI-1:0][7:0] left;
  int n[NI],primes[NI],cq[NI],ars[NI],crossed[NI],cycle;
  function automatic byte pattern(input logic [63:0] p);return 8'(p^(p>>5)^(p>>13));endfunction
  function automatic logic [63:0] src(int l);return 64'hff3+64'(l)*'h8000;endfunction
  lpu_program_load_system #(.M(M)) loadsys(.clk_i(clk),.rst_ni(rst),.clear_i(clear),.cmd_valid(cv),
    .cmd_bad(bad),.cmd,.consume(take),.completed(done),.failed(fail),.events('0),.signal_evt(signals),
    .av,.ar,.a,.rv,.rr,.r,.valid_o(v),.ready_i(ready),.rec_o(rec),.chain_idle(empty),.route_fault(rf),
    .rings_idle(!(|cv)),.sink_fault('0),.ack_i(ack),.i_pending_bytes_o(backlog),.i_wait_o(waiting),
    .program_load_complete_o(complete),.quiescent_o(quiet),.first_fault_o(first));
  lpu_program_distribute_system #(.M(M)) dist_i(.clk_i(clk),.rst_ni(rst),.clear_i(clear),
    .valid_i(v),.ready_o(ready),.rec_i(rec),.bank_valid_o(bv),.bank_ready_i(br),.region_o(region),
    .outer_valid_o(outer_v),.outer_ready_i('1),.outer_o(outer),.vx_valid_o(vxv),.vx_ready_i('1),
    .vx_o(vx),.idle_o(empty),.fault_o(rf),.ack_o(ack),.qready('0),.qerr('0));
  for(genvar l=0;l<NI;l++)begin:g_model
    localparam int B=104*(l/IL)+102+l%IL;
    assign ar[l]=!serving[l]&&(cycle%5!=1);
    assign rv[l]=serving[l];
    always_comb begin
      r[l]='0;r[l].last=left[l]==1;
      for(int j=0;j<32;j++)r[l].data[8*j+:8]=pattern(pos[l]+j);
    end
    wire record_t word_r=region[7*l+6];
    always @(posedge clk)if(rst)begin
      if(av[l]&&ar[l])begin
        if(serving[l]||a[l].addr[4:0]!=0||int'(a[l].addr[11:0])+32*(int'(a[l].len)+1)>4096)$fatal(1,"illegal AR");
        if(a[l].addr[11:0]==0)crossed[l]++;
        pos[l]<=a[l].addr;left[l]<=a[l].len+1'b1;serving[l]<=1;ars[l]++;
      end
      if(rv[l]&&rr[l])begin pos[l]<=pos[l]+32;left[l]<=left[l]-1'b1;if(left[l]==1)serving[l]<=0;end
      if(done[l])cq[l]++;
      if(bv[B]&&br[B])begin
        if(word_r.prime)begin if(n[l]!=NW||primes[l]++)$fatal(1,"early/duplicate PRIME");end
        else begin
          if(word_r.addr!==17'(7+n[l])||word_r.strb!=7||word_r.last!=(n[l]==NW-1))$fatal(1,"metadata");
          for(int j=0;j<12;j++)if(word_r.data[j*8+:8]!==pattern(src(l)+12*n[l]+j))
            $fatal(1,"byte mismatch lane=%0d word=%0d byte=%0d",l,n[l],j);
          n[l]++;
        end
      end
    end
  end
  always_comb br=(cycle%19<10)?'1:'0;
  always @(posedge clk)if(rst)begin cycle++;cv<=cv&~take;
    if(cycle>6000)$fatal(1,"timeout live=%b words=%0d fault=%h",loadsys.g_lane[0].live,n[0],first);
  end
  initial begin
    cv=0;bad=0;serving=0;foreach(cmd[i])cmd[i]='0;
    repeat(3)@(negedge clk);rst=1;
    foreach(cmd[i])begin cmd[i].hem=i/IL;cmd[i].kind=0;cmd[i].queue_id=102+i%IL;
      cmd[i].addr=src(i);cmd[i].base=7;cmd[i].bytes=NW*12;cmd[i].words=NW;end
    cv='1;wait(!cv);wait(&done || cq[0]>0);
    foreach(cmd[i])begin wait(cq[i]==1);if(n[i]!=NW||primes[i]!=1||ars[i]<3||!crossed[i])$fatal(1,"lane scoreboard");end
    @(negedge clk);foreach(cmd[i])cmd[i].opcode=END_PROGRAM;cv='1;
    wait(!cv);wait(complete);if(first.valid||backlog)$fatal(1,"bad completion");
    @(negedge clk);clear=1;@(negedge clk);clear=0;cmd[0].hem=1;cmd[0].opcode=LOAD_IMEM;cv=1;
    wait(first.valid);if(first.kind!=0||first.queue_id!=102||first.code!=PROGRAM_FAULT_ROUTE)$fatal(1,"first fault %h",first);
    @(negedge clk);cmd[0].queue_id=78;repeat(3)@(negedge clk);
    if(first.queue_id!=102||complete||(|av))$fatal(1,"wrong-lane issued AR or replaced fault");
    $display("PASS B_PARALLEL_LOAD M=%0d 4KiB_split bytes=%0d lanes=%0d",M,NW*12*NI,NI);$finish;
  end
endmodule
