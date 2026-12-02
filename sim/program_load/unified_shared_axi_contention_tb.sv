// No FU injection: read/write clients exercise the physical manager ports together.
module shared_axi_probe #(parameter W=128)(input logic clk, output logic passed);
  localparam N=256/W;
  logic rst=0,pv=0,dv=0,pr,dr,prv,prr=0,drv,drr=0,dlast;
  logic awv=0,wv=0,av,wvalid,arvalid,arready=0,awready=0,wready=0;
  logic rv=0,rl=0,bv=0,bout,br,rr,iso;
  logic [7:0] arid,awid,rid=0,bid=1,arlen;
  logic [63:0] araddr;logic [W-1:0] rd=0,dd,wd;logic [255:0] pd;logic [1:0] pe;
  lpu_dma_shared_axi #(.W(W)) dut(.clk_i(clk),.rst_ni(rst),
    .pv,.pa(64'h1020),.pr,.prv,.prr,.pd,.pe,.dv,.da(64'h3400),.dl(8'd0),.dr,.drv,.drr,.dd,.dlast,
    .data_r_expected(1'b1),.data_last_expected(1'b1),.data_b_expected(1'b1),
    .d_awvalid(awv),.d_awaddr(64'h5800),.d_awlen(8'd0),.d_wvalid(wv),.d_wdata({W/8{8'hb4}}),
    .d_wlast(1'b1),.d_bvalid(bout),.isolated_o(iso),.m_axi_araddr_o(araddr),.m_axi_arid_o(arid),
    .m_axi_arlen_o(arlen),.m_axi_arvalid_o(arvalid),.m_axi_arready_i(arready),
    .m_axi_awid_o(awid),.m_axi_awvalid_o(av),.m_axi_awready_i(awready),
    .m_axi_wvalid_o(wvalid),.m_axi_wready_i(wready),.m_axi_wdata_o(wd),
    .m_axi_rvalid_i(rv),.m_axi_rready_o(rr),.m_axi_rid_i(rid),.m_axi_rlast_i(rl),
    .m_axi_rdata_i(rd),.m_axi_rresp_i(2'd0),.m_axi_bvalid_i(bv),.m_axi_bready_o(br),.m_axi_bid_i(bid),.m_axi_bresp_i(2'd0));
  task automatic ck(input logic v,input string msg);if(v!==1'b1)$fatal(1,"%s W=%0d",msg,W);endtask
  initial begin
    passed=0;repeat(3)@(negedge clk);rst=1;pv=1;dv=1;wv=1;wready=1;
    @(posedge clk);ck(wvalid && !av && wd=={W/8{8'hb4}},"W before AW");@(negedge clk);wv=0;
    repeat(3)begin @(posedge clk);ck(arvalid && arid==0 && araddr=='h1020 && arlen==N-1 && !pr && !dr,"stalled owner changed");end
    @(negedge clk);arready=1;awv=1;awready=1;
    @(posedge clk);ck(pr && !dr && av && awid==1,"program AR and delayed AW");@(negedge clk);pv=0;awv=0;
    @(posedge clk);ck(dr && arid==1 && araddr=='h3400,"data AR after program");@(negedge clk);dv=0;
    // R for the second address arrives first; no downstream client is ready.
    rid=1;rv=1;rd={W/8{8'h51}};rl=1;
    @(posedge clk);ck(rr && !iso,"data ingress");@(negedge clk);rid=0;
    for(int i=0;i<N;i++)begin rd={W/8{8'(8'ha0+i)}};rl=i==N-1;
      @(posedge clk);ck(rr && drv && !drr,"program R while data buffered");@(negedge clk);end
    rv=0;bv=1;
    @(posedge clk);ck(br && bout && prv && drv && !iso,"B while both read outputs stalled");@(negedge clk);bv=0;
    repeat(5)begin @(posedge clk);ck(prv && drv && dd=={W/8{8'h51}} && pe==0 && dlast,"buffer retention");
      for(int i=0;i<N;i++)ck(pd[i*W+:W]=={W/8{8'(8'ha0+i)}},"program packing");end
    @(negedge clk);drr=1;prr=1;@(negedge clk);ck(!prv && !drv && !iso,"retirement");
    passed=1;
  end
endmodule
module unified_shared_axi_contention_tb;
 logic clk=0,a,b;always #5 clk=~clk;
 shared_axi_probe #(128) a16(clk,a);shared_axi_probe #(256) a32(clk,b);
 initial begin wait(a&&b);$display("PASS shared AXI mixed16/32: concurrent readers, AR hold, reverse R, W-before-AW, B under both output stalls");$finish;end
 initial begin repeat(120)@(posedge clk);$fatal(1,"timeout");end
endmodule
