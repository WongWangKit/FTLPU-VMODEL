module dist_control_tb;
  import lpu_dma_abi_pkg::*;
  bit clk,rst;
  always #1 clk=!clk;
  lite_in_t ci;lite_out_t co;
  bit [1:0] pv;
  bit [1:0][2:0] lane;
  bit [1:0][255:0] data;
  wire [1:0] ready;
  wire [23:0] reserve,room,pending;
  wire [23:0][63:0] addr;
  wire [15:0] valid,bad,taken;
  wire [15:0][511:0] desc;
  bit [15:0] pop,done,fail;
  wire iso,req,rr,irq,start,clear;
  bit rv;
  rd_rsp_t r;
  wire [63:0] ev,offered;
  bit [23:0][7:0] dep,sig;
  bit [1:0] page;
  wire [23:0] allow,reject;
  wire dep_fault;
  wire [1:0] page_credit;
  lpu_dma_descriptor_ingress #(.N(16),.BEATS(2),.PORTS(2)) fetch(
    .clk_i(clk),.rst_ni(rst),.push_valid(pv),.push_lane(lane),.push_data(data),
    .push_ready(ready),.push_room(room[19:4]),.reserve(reserve[19:4]),.isolated(iso),
    .pending(pending[19:4]),.addr(addr[19:4]),.fetched(taken),.valid,.bad,.descriptor(desc),
    .consume(pop),.req_valid(req),.req_ready(1'b1),.rsp_valid(rv),.rsp_ready(rr),.rsp(r));
  assign reserve[3:0]=0;assign reserve[23:20]=0;
  lpu_dma_control_csr #(.ARM(1)) csr(
    .clk_i(clk),.rst_ni(rst),.awvalid(ci.av),.wvalid(ci.wv),.bready(1'b1),
    .arvalid(ci.rv),.rready(1'b1),.awaddr(ci.wa),.araddr(ci.ra),.wdata(ci.data),.wstrb(ci.strb),
    .awready(co.ar),.wready(co.wr),.bvalid(co.bv),.arready(co.rar),.rvalid(co.rv),
    .bresp(co.b),.rresp(co.r),.rdata(co.data),.isolated('0),.rd_fire('0),.wr_fire('0),
    .take({4'b0,pop,4'b0}),.dep,.signal_num(sig),.retire_id(sig),.page_free(page),.page_watch(1'b0),.page_credit,
    .allow,.reject,.offered,.dep_fault,
    .reserve,.push_room(room),.tcm_fault({1'b0,iso,1'b0}),.native_fault('0),.pending,.desc_addr(addr),
    .fetched({4'd0,taken,4'd0}),.completed({4'd0,done,4'd0}),.failed({4'd0,fail,4'd0}),
    .wwbad(1'b1),.wrbad(1'b1),.wrd('0),.first_fault('0),.start_ready(1'b0),
    .prog_running(1'b0),.prog_done(1'b0),.prog_quiet(1'b1),.prog_start(start),.prog_reset(clear),.irq,
    .q_enabled(1'b0),.qfb('0),.events_set('0),.events(ev));
  task automatic wr(int a,int v,bit reject=0);
    @(negedge clk);ci.wa=a;ci.data=v;ci.av=1;
    @(negedge clk);ci.av=0;ci.wv=1;
    @(negedge clk);ci.wv=0;
    do @(posedge clk);while(!co.bv);
    if(co.b!==(reject?2:0))$fatal(1,"write %h %h response %b",a,v,co.b);
  endtask
  task automatic rd(int a,int want);
    @(negedge clk);ci.rv=1;ci.ra=a;
    @(negedge clk);ci.rv=0;
    if(!co.rv||co.data!==want||co.r!==0)$fatal(1,"read %h %h expected %h",a,co.data,want);
  endtask
  task automatic beat(int l,int v,bit accept);
    @(negedge clk);pv=1;lane[0]=l;data[0]=v;
    @(posedge clk);if(ready[0]!==accept)$fatal(1,"push %d %d",l,v);
    @(negedge clk);pv=0;
  endtask
  initial begin #4000;$fatal(1,"timeout");end
  initial begin
    ci='0;ci.strb=15;repeat(4)@(negedge clk);rst=1;
    beat(0,77,1);beat(1,88,0);
    if(|valid)$fatal(1,"partial visible");
    rst=0;repeat(3)@(negedge clk);rst=1;
    rd('h200c,0);rd('h2010,0);rd(0,'h23041004);
    wr(4,4,1);wr('h20,1,1);wr('h20,2);
    wr('h4004,'hc0000000);if(|ev[63:62])$fatal(1,"forged ready");
    wr('h4214,32'h304); // D0 -> D1 signal 3
    wr('h4210,32'h505,1); // reverse would create a cycle
    wr('h4218,32'h718); // PAGE_FREE0 -> D2 signal 7
    dep[5]=8'h83;dep[6]=8'h87;sig[4]=8'h83;
    wr('h4000,8);
    if(allow[5])$fatal(1,"software spoofed directed event");
    @(negedge clk);page=1;@(negedge clk);page=0;
    repeat(2)@(negedge clk);
    if(!allow[6]||!offered[7]||reject[6])$fatal(1,"page not delivered");
    wr('h4010,'h10000010);wr('h30,4);
    for(int i=0;i<8;i++)begin
      beat(0,2*i,1);beat(0,2*i+1,1);
    end
    beat(0,32,0);beat(1,70,1);beat(1,71,1);
    if(!irq||desc[1]!=={256'd71,256'd70})$fatal(1,"timeout or lane isolation");
    rd('h2014,0);rd('h2010,8);wr('h2010,1,1);
    @(negedge clk);
    for(int i=0;i<8;i++)begin
      if(!valid[0]||desc[0]!=={256'(2*i+1),256'(2*i)}||bad[0])$fatal(1,"packet order");
      pop=1;done=1;fail=i==7;@(negedge clk);
    end
    pop=2;done=2;fail=0;
    if(!allow[5]||reject[5])$fatal(1,"first occurrence");
    @(negedge clk);pop=0;done=0;
    for(int i=1;i<8;i++)begin
      beat(1,10,1);beat(1,11,1);
      if(!allow[5]||reject[5]!=(i==7))$fatal(1,"wrong result occurrence=%0d",i);
      pop=2;done=2;@(negedge clk);pop=0;done=0;
    end
    beat(2,10,1);beat(2,11,1);pop=4;done=4;
    @(negedge clk);pop=0;done=0;
    if(allow[5]||allow[6]||dep_fault)$fatal(1,"duplicate token");
    @(negedge clk);
    // page models the manager's registered output; check prior to committing it.
    for(int n=0;n<16;n++)begin
      if(!page_credit[0])$fatal(1,"early page stop %d",n);
      page=1;@(negedge clk);page=0;@(negedge clk);
    end
    if(page_credit!==2'b10)$fatal(1,"17th release escaped or B blocked");
    page=0;repeat(2)@(negedge clk);
    wr('h4280,1,1);
    repeat(16)begin
      beat(2,10,1);beat(2,11,1);
      if(!allow[6]||reject[6])$fatal(1,"free lost");
      pop=4;done=4;@(negedge clk);pop=0;done=0;
    end
    if(allow[6]||dep_fault||page_credit!=3)$fatal(1,"credit leak");
    wr('h4280,1);
    rd('h2014,8);rd('h2018,1);wr('h4014,'h10000010);
    if(irq)$fatal(1,"sticky IRQ");
    wr('h2000,32,1);wr('h2000,4096);wr('h2008,3);wr('h2010,9);
    wait(rr);@(negedge clk);rv=1;r='{256'h5,2'd0,1'b1};
    @(negedge clk);rv=0;
    if(!iso||!valid[0]||!bad[0])$fatal(1,"early RLAST not contained");
    $display("PASS DIST_CONTROL ARM half-reset lane-lock CQ=8 errors=1 timeout IRQ RLAST dependency-error page-free");$finish;
  end
endmodule
