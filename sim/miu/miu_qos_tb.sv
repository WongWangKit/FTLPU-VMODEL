`timescale 1ns/1ps
// The same read switch and physical DDR service model as the product bench.
// Here the D consumer's READY is independently controllable for exactly 1000 clocks.
module miu_qos_tb import lpu_miu_cfg_pkg::*; #(parameter int M=6,T=4,parameter bit ARM=0);
  localparam int NI=ni(M),N=2+NI+M;
  bit clk,rst,striped,with_i,with_d,stop_d;always #1 clk=~clk;
  logic [N-1:0] v,take,rv,ready;rd_req_t req[N];rd_rsp_t rsp[N];
  logic [M-1:0] ar,arready,r,rready,iso,disabled;ax_t ax[M];r_t rd[M];mc_in_t rx[M];mc_out_t tx[M];
  int sent[N],seen[N],beats[M],borrowed,ires,iclient,goal,counter,start_ar;bit sampling;
  longint unsigned rb,wb;string name;
  wire [M-1:0] dm,im;
  logic [31:0] backlog; bit waiting,read_mode;
  wire [31:0] mode_read;wire mode_valid;wire [1:0] mode_resp;
  lpu_miu_csr #(.M(M),.ARM(ARM)) csr(.clk_i(clk),.rst_ni(rst),
    .awvalid(1'b0),.wvalid(1'b0),.bready(1'b1),.awaddr('0),.wdata('0),.wstrb('0),
    .arvalid(read_mode),.araddr(16'h4),.rready(1'b1),.rvalid(mode_valid),.rdata(mode_read),.rresp(mode_resp),
    .isolated(iso),.rd_fire(ar&arready),.wr_fire('0),.i_pending_bytes(backlog),.i_wait(waiting),
    .i_mask(im),.d_mask(dm),.fetched('0),.completed('0),.failed('0),.wwbad('0),.wrbad('0),
    .wrd('0),.first_fault('0),.start_ready(1'b0),.prog_running(1'b0),.prog_done(1'b0),.prog_quiet(1'b1),.q_enabled(1'b0),.qfb('0),.events_set('0));
  lpu_miu #(.M(M)) dut(.clk_i(clk),.rst_ni(rst),.striped_i(striped),.stripe_size_i(0),.i_mask(im),.d_mask(dm),
    .external_quarantine(disabled),.req_valid(v),.req_ready(take),.req,.rsp_valid(rv),.rsp_ready(ready),.rsp,
    .arvalid(ar),.arready,.ar(ax),.rvalid(r),.rready,.r(rd),.port_isolated(iso));
  for(genvar p=0;p<M;p++)begin
    assign tx[p]='{arvalid:ar[p],ar:ax[p],rready:rready[p],default:'0};
    assign {arready[p],r[p],rd[p]}={rx[p].arready,rx[p].rvalid,rx[p].r};
  end
  ddr4_dual_channel #(.M(M)) dram(.clk,.rst_n(rst),.req(tx),.rsp(rx),.inject_unknown('0),
    .poison(1'b0),.poison_b(1'b0),.poison_addr(64'b0),.rbytes(rb),.wbytes(wb));
  for(genvar c=0;c<N;c++)begin
    localparam bit I=c>=2&&c<NI+2,D=c>=NI+2;
    wire [63:0] src=64'(c)*64'h8000000;
    // Stripe case visits every physical stripe exactly once per ordinal.
    assign req[c]='{addr:src+64'(sent[c])*(striped?256:1024),len:striped?0:31};
    assign v[c]=rst&&sent[c]<goal&&((I&&with_i)||(D&&with_d));
    assign ready[c]=I||(D&&!stop_d);
  end
  always @(posedge clk)if(!rst)begin
    foreach(sent[c])begin sent[c]=0;seen[c]=0;end foreach(beats[p])beats[p]=0;
    borrowed=0;ires=0;iclient=0;counter=0;start_ar=-1;
  end else begin
    for(int p=0;p<M;p++)begin
      if(ar[p]&&arready[p]&&im[p])begin
        if(ax[p].id[7:6]==DATA&&!with_i)borrowed++;
        if(ax[p].id[7:6]==INS&&start_ar<0)start_ar=counter;
      end
      if(r[p]&&rready[p])begin
        if(rd[p].resp!==0)$fatal(1,"unexpected healthy-port error");
        if(rd[p].id[7:6]==DATA)beats[p]++;
        if(sampling&&im[p]&&rd[p].id[7:6]==INS)ires++;
      end
    end
    for(int c=0;c<N;c++)begin
      if(v[c]&&take[c])sent[c]<=sent[c]+1;
      if(rv[c]&&ready[c])begin
        if(rsp[c].resp!==0)$fatal(1,"unexpected ordered client error");
        if(rsp[c].last)seen[c]<=seen[c]+1;
        if(sampling&&c>=2&&c<2+NI)iclient++;
      end
    end
    counter++;
    if(counter>100000)$fatal(1,"QoS timeout");
  end
  task automatic reset_case(input int k,input bit stripe);
    @(negedge clk);rst=0;sampling=0;disabled=~M'((1<<k)-1);with_d=0;with_i=0;stop_d=0;striped=stripe;
    backlog=0;waiting=0;read_mode=0;
    repeat(5)@(negedge clk);rst=1;repeat(3)@(negedge clk);
    read_mode=1;@(negedge clk);read_mode=0;
    if({mode_valid,mode_resp,mode_read}!=={1'b1,2'b0,32'(ARM?STEADY:AUTO_MODE)})
      $fatal(1,"incorrect reset MODE %h",mode_read);
    if(dm!==M'((1<<md0(M))-1)||im!==~dm)$fatal(1,"reset quotas");
    backlog=(M-md0(M))*2048+1;@(negedge clk);
    if(dm!==M'((1<<default_data_ports(M,ARM?STEADY:BOOT))-1)||im!==~dm)$fatal(1,"high backlog quota");
    backlog=0;waiting=1;@(negedge clk);
    if(dm!==M'((1<<default_data_ports(M,ARM?STEADY:BOOT))-1))$fatal(1,"premature downshift");
    waiting=0;@(negedge clk);
    if(dm!==M'((1<<md0(M))-1)||im!==~dm)$fatal(1,"low backlog quota");
  endtask
`ifdef MIU_FSDB
  initial begin
    string f;int first,last;
    if($value$plusargs("FSDB=%s",f))begin
      if(!$value$plusargs("FROM=%d",first)||!$value$plusargs("UNTIL=%d",last)||first<0||first>=last)$fatal(1,"FSDB window");
      repeat(first)@(posedge clk);$fsdbDumpfile(f);$fsdbDumpvars(0,miu_qos_tb);
      repeat(last-first)@(posedge clk);$fsdbDumpoff;
    end
  end
`endif
  task automatic balance(input int k,input bit stripe_mode);
    int total;bit drained;
    reset_case(k,stripe_mode);goal=64*k;with_d=1;
    do begin @(negedge clk);drained=1;for(int c=2+NI;c<N;c++)drained&=seen[c]==goal;end while(!drained);
    total=beats.sum();if(total!=M*goal*(stripe_mode?1:32)||iso!==disabled)$fatal(1,"physical volume/isolation K=%d",k);
    for(int p=0;p<M;p++)begin
      int delta;delta=k*beats[p]-total;if(delta<0)delta=-delta;
      if(p<k?100*delta>=5*total:beats[p]!=0)$fatal(1,"stripe deviation K=%d port=%d beats=%d sum=%d",k,p,beats[p],total);
    end
    $display("STRIPE K=%0d folded=%0b physical_Rbeats=%p",k,stripe_mode,beats);
  endtask
  task automatic hol(input bit stall,output int physical,useful);
    int arrival;
    reset_case(M,0);goal=100000;with_d=1;
    repeat(160)@(negedge clk);
    if(!borrowed)$fatal(1,"no D use of reserved I ports before reclaim");
    with_i=1;arrival=counter;
    while(start_ar<0&&counter-arrival<=32)@(negedge clk);
    if(start_ar<arrival||start_ar-arrival>32)$fatal(1,"I quota not reclaimed within 32 clocks");
    repeat(256)@(negedge clk);stop_d=stall;sampling=1;
    repeat(1000)@(negedge clk);sampling=0;physical=ires;useful=iclient;
    if(!physical||!useful)$fatal(1,"vacuous I service measurement");
    $display("HOL stall=%0d reclaim=%0d cycles=1000 I_reserved_beats=%0d I_client_beats=%0d",stall,start_ar-arrival,physical,useful);
  endtask
  initial begin
    int base_i,base_c,blocked_i,blocked_c;
    if(!$value$plusargs("CASE=%s",name))$fatal(1,"missing CASE");
    if(name=="BALANCE")begin
      for(int k=3;k<=M;k++)if(k inside {3,5,6,7})begin balance(k,1);balance(k,0);end
    end else if(name=="HOL")begin
      hol(0,base_i,base_c);hol(1,blocked_i,blocked_c);
      if(blocked_i<base_i)$fatal(1,"I reserved service lost under D backpressure: %0d < %0d",blocked_i,base_i);
    end else $fatal(1,"unknown QoS workload");
    $display("PASS scope=DMA_boundary case=%s M=%0d T=%0d",name,M,T);$finish;
  end
endmodule
