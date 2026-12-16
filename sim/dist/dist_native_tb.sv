module dist_native_tb import lpu_dist_pkg::*; #(parameter int T=4);
  bit clk,rst,start,wv,coll;
  always #1 clk=!clk;
  native_req_t [19:0] req;
  native_rsp_t [19:0] rsp;
  wire ready,idle,fault;
  window_t w;
  wire [39:0] rel;
  wire [103:0] cmd_v;
  wire [103:0][31:0] cmd;
  wire [T*32-1:0] west;
  wire [T*2048-1:0] data;
  bit [103:0] hold;
  bit [103:0][T-1:0] commit='1;
  lpu_dist_native #(.T(T),.F(52)) dut(
    .clk_i(clk),.rst_ni(rst),.req_i(req),.rsp_o(rsp),
    .window_i(w),.window_valid_i(wv),.window_ready_o(ready),
    .phase_start_i(start),.generation_i(64'd8),.phase_i(32'd2),
    .idle_o(idle),.fault_o(fault),.released_o(rel),.reserved_i(hold),.bank_fault('0),
    .committed(commit),.east_v('1),.east_d('1),.collision(coll),
    .cmd_v,.cmd,.west_v(west),.west_d(data));
  int c,sent[20],returned[20],crossed,release_count;
  bit [103:0] exp_cmd[1024];
  bit [T*32-1:0] injection[1024];
  bit [19:0][1:0] expected[1024];
  bit errors;
  task automatic setup(int endpoint,bit store,int bank,bit slot,int quota,int limit=900);
    @(negedge clk);wv=1;
    w='{64'd8,32'd2,32'(c),32'd0,32'(limit),32'(quota),7'(bank),4'(endpoint),store,slot};
    @(posedge clk);if(!ready)$fatal(1,"window");
    @(negedge clk);wv=0;
  endtask
  always @(posedge clk)if(rst)begin
    c++;
    if(c>990)$fatal(1,"timeout");
    if(cmd_v!==exp_cmd[c]||west!==injection[c])$fatal(1,"command or wire mismatch at %d",c);
    release_count+=$countones(rel);
    for(int i=0;i<20;i++)begin
      if(req[i].valid&&rsp[i].ready)begin
        int d,b,last;
        b=req[i].bank;d=15-b/8;last=c+d+T+2+(i<10?0:d);
        if(exp_cmd[c+d+1][b])$fatal(1,"double issue");
        exp_cmd[c+d+1][b]=1;
        if(i<10)for(int t=0;t<T;t++)injection[c+1+t][32*t+fixed_sr(i)]=1;
        expected[last][i][req[i].ctx]=1;
        sent[i]++;
      end
      if(rsp[i].ret!==expected[c][i])$fatal(1,"return identity c=%0d lane=%0d got=%b expected=%b",c,i,rsp[i].ret,expected[c][i]);
      if(|rsp[i].ret)begin
        if(!errors&&|rsp[i].err)$fatal(1,"unexpected error");
        returned[i]+=$countones(rsp[i].ret);
        if(&rsp[i].ret)crossed++;
        if(i>=10&&rsp[i].data[T*64-1:0]!=='1)$fatal(1,"store capture");
      end
    end
  end
  initial begin
    req='0;repeat(3)@(negedge clk);rst=1;
    setup(0,0,0,0,1);setup(0,0,8,1,1);
    setup(1,0,3,0,100);setup(1,1,4,0,100);
    setup(6,0,6,0,4);setup(9,1,6,0,4);
    setup(2,0,1,0,40,32);setup(3,0,2,0,1,10);
    setup(7,0,5,0,1);
    start=1;@(negedge clk);start=0;
    req[0]='{1'b1,1'b0,7'd0,15'd1,256'd11};
    req[1]='{1'b1,1'b0,7'd3,15'd2,256'd22};
    req[11]='{1'b1,1'b0,7'd4,15'd3,256'd0};
    req[2]='{1'b1,1'b0,7'd1,15'd4,256'd33};
    req[3]='{1'b1,1'b0,7'd2,15'd5,256'd44};
    req[6]='{1'b1,1'b0,7'd6,15'd6,256'd55};
    req[19]='{1'b1,1'b0,7'd6,15'd7,256'd0};
    hold[6]=1;
    @(negedge clk);req[0].ctx=1;req[0].bank=8;
    @(negedge clk);req[0].valid=0;
    if(sent[0]!=2||sent[6]+sent[19]!=0)$fatal(1,"switch or reserve");
    hold[6]=0;
    repeat(98)@(negedge clk);
    if(sent[1]!=100||sent[11]!=100||sent[2]!=32-(16+T)||sent[3]!=0)$fatal(1,"gap or cutoff %d %d %d %d",sent[1],sent[11],sent[2],sent[3]);
    repeat(260)@(negedge clk);req='0;
    if(!idle||crossed!=1||sent[6]!=4||sent[19]!=4||release_count!=8)$fatal(1,"fairness/release cross=%0d releases=%0d",crossed,release_count);
    for(int i=0;i<20;i++)if(sent[i]!=returned[i])$fatal(1,"debt");
    errors=1;commit[5][T-1]=0;
    req[7]='{1'b1,1'b0,7'd5,15'd9,256'd1};
    @(negedge clk);req='0;
    wait(rsp[7].ret[0]);@(negedge clk);
    if(!fault||!rsp[7].err[0])$fatal(1,"lost tile accepted");
    // Hold two slots. A third bank must wait, and a revoke stops launches
    // immediately without cancelling the outstanding vector or releasing early.
    @(negedge clk);rst=0;repeat(3)@(negedge clk);rst=1;
    commit='1;errors=0;
    setup(4,0,16,0,12);
    begin
      window_t old;
      old=w;
      setup(4,0,17,1,12);
      w.bank=18;w.slot=0;w.seq=c;wv=1;
      @(posedge clk);if(ready)$fatal(1,"overwrote occupied grant");
      @(negedge clk);wv=0;start=1;
      @(negedge clk);start=0;
      req[4]='{1'b1,1'b0,7'd16,15'd9,256'd123};
      @(negedge clk);w=old;w.first=0;w.limit=0;w.quota=0;wv=1;
      @(posedge clk);if(!ready||rsp[4].ready)$fatal(1,"late revoke");
      @(negedge clk);wv=0;
      while(!rel[8])@(negedge clk);
      if(!idle||sent[4]!=1||returned[4]!=1||fault)$fatal(1,"revoked flight");
      req='0;
      w=old;wv=1;
      @(negedge clk);if(!fault)$fatal(1,"stale seq");
    end
    $display("PASS DIST_NATIVE T=%0d double=%0d consecutive=%0d/%0d cutoff=%0d contenders=%0d/%0d",T,crossed,sent[1],sent[11],sent[2],sent[6],sent[19]);$finish;
  end
endmodule
