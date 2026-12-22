module dist_native_tb import lpu_dma_topology_pkg::*; #(parameter int T=4);
  bit clk,rst,start,wv,coll;
  always #1 clk=!clk;
  native_req_t [19:0] req;
  native_rsp_t [19:0] rsp;
  wire ready,idle,fault,can_switch;
  wire [103:0] busy;
  bit remote_clear=1;
  int phase=2;
  window_t w;
  wire [39:0] rel;
  wire [103:0] cmd_v;
  wire [103:0][31:0] cmd;
  wire [T*32-1:0] west;
  wire [T*2048-1:0] data;
  bit [103:0] hold;
  bit [103:0][T-1:0] commit='1;
  lpu_dma_native_transport #(.T(T),.F(52)) dut(
    .clk_i(clk),.rst_ni(rst),.req_i(req),.rsp_o(rsp),
    .window_i(w),.window_valid_i(wv),.window_ready_o(ready),
    .phase_start_i(start),.generation_i(64'd8),.phase_i(phase),
    .phase_ready_o(can_switch),.phase_permit_i(can_switch&&remote_clear),.bank_busy_o(busy),
    .idle_o(idle),.fault_o(fault),.released_o(rel),.reserved_i(hold),.bank_fault('0),
    .committed(commit),.east_v('1),.east_d('1),.collision(coll),
    .cmd_v,.cmd,.west_v(west),.west_d(data));
  int c,sent[20],returned[20],crossed,release_count;
  bit [103:0] exp_cmd[8192];
  bit [T*32-1:0] injection[8192];
  bit [19:0][1:0] expected[8192];
  bit errors;
  int first[20],last_at[20],early_end,paired,phase_start;
  bit [103:0] tested;
  int cmd_count[104];
  bit [31:0] exp_word[8192][104];
  task automatic restart();
    @(negedge clk);rst=0;wv=0;req='0;hold='0;commit='1;errors=0;
    repeat(3)@(negedge clk);rst=1;
  endtask
  task automatic begin_phase();
    start=1;@(negedge clk);start=0;
    if(!fault)phase_start=c+1;
  endtask
  task automatic setup(int endpoint,bit store,int bank,bit slot,int quota,int limit=900,int from_cycle=0);
    @(negedge clk);wv=1;
    w='{64'd8,32'd2,32'(c),32'(from_cycle),32'(limit),32'(quota),7'(bank),4'(endpoint),store,slot};
    @(posedge clk);if(!ready)$fatal(1,"window");
    @(negedge clk);wv=0;
  endtask
  always @(posedge clk)if(rst)begin
    c++;
    if(c>8150)$fatal(1,"timeout");
    if(cmd_v!==exp_cmd[c]||west!==injection[c])$fatal(1,"command or wire mismatch at %d",c);
    for(int b=0;b<104;b++)if(cmd_v[b])begin
      if(!busy[b] || cmd[b]!==exp_word[c][b])$fatal(1,"Bank %0d stale command at %0d",b,c);
      cmd_count[b]++;tested[b]=1;
    end
    if(dut.g_group[0].u_arbiter.closing[0] && !cmd_count[0])early_end++;
    release_count+=$countones(rel);
    for(int i=0;i<20;i++)begin
      if(req[i].valid&&rsp[i].ready)begin
        int d,b,last;
        b=req[i].bank;d=15-b/8;last=c+d+T+2+(i<10?0:d);
        if(exp_cmd[c+d+1][b])$fatal(1,"double issue");
        exp_cmd[c+d+1][b]=1;
        exp_word[c+d+1][b]={2'b00,req[i].row,6'b0,(i<10),fixed_sr(i%10),2'b0,(i<10)};
        if(i<10)for(int t=0;t<T;t++)injection[c+1+t][32*t+fixed_sr(i)]=1;
        if(expected[last][i][req[i].ctx])paired++;
        while(expected[last][i][req[i].ctx])last++;
        if(!sent[i])first[i]=c;
        if((i==1 || i==11) && sent[i]>0 && sent[i]<100 && c!=last_at[i]+1)
          $fatal(1,"fixed bubble at c=%0d lane=%0d",c,i);
        last_at[i]=c;
        expected[last][i][req[i].ctx]=1;
        sent[i]++;
      end
      if(rsp[i].ret!==expected[c][i])$fatal(1,"return identity c=%0d lane=%0d got=%b expected=%b",c,i,rsp[i].ret,expected[c][i]);
      if(|rsp[i].ret)begin
        if(!errors&&|rsp[i].err)$fatal(1,"unexpected error");
        returned[i]+=$countones(rsp[i].ret);
        if(returned[i]>sent[i])$fatal(1,"excess completion");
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
    setup(2,0,1,0,40,80,48);setup(3,0,2,0,1,10);
    setup(7,0,5,0,1);
    begin_phase();
    req[0]='{1'b1,1'b0,7'd0,15'd1,256'd11};
    req[1]='{1'b1,1'b0,7'd3,15'd2,256'd22};
    req[11]='{1'b1,1'b0,7'd4,15'd3,256'd0};
    req[2]='{1'b1,1'b0,7'd1,15'd4,256'd33};
    req[3]='{1'b1,1'b0,7'd2,15'd5,256'd44};
    req[6]='{1'b1,1'b0,7'd6,15'd6,256'd55};
    req[19]='{1'b1,1'b0,7'd6,15'd7,256'd0};
    hold[6]=1;
    while(!sent[0])@(negedge clk);req[0].ctx=1;req[0].bank=8;
    @(negedge clk);req[0].valid=0;
    if(sent[0]!=2||sent[6]+sent[19]!=0)$fatal(1,"switch or reserve");
    hold[6]=0;
    while(sent[1]<100 || sent[11]<100)@(negedge clk);
    $display("NATIVE cold=%0d/%0d stream=%0d/%0d cutoff=%0d[%0d,%0d]",first[1]-phase_start,first[11]-phase_start,last_at[1]-first[1]+1,last_at[11]-first[11]+1,sent[2],first[2]-phase_start,last_at[2]-phase_start);
    if(first[2]!=phase_start+48 || !early_end)$fatal(1,"lead or premature release");
    if(sent[1]!=100||sent[11]!=100||sent[2]!=32-(16+T)||sent[3]!=0)$fatal(1,"gap or cutoff %d %d %d %d",sent[1],sent[11],sent[2],sent[3]);
    repeat(260)@(negedge clk);req='0;
    if(!idle||crossed!=1||sent[6]!=4||sent[19]!=4||release_count!=8)$fatal(1,"fairness/release cross=%0d releases=%0d",crossed,release_count);
    for(int i=0;i<20;i++)if(sent[i]!=returned[i])$fatal(1,"debt");
    errors=1;commit[5][T-1]=0;
    req[7]='{1'b1,1'b0,7'd5,15'd9,256'd1};
    while(!sent[7])@(negedge clk);req='0;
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
      while(!sent[4])@(negedge clk);
      w=old;w.first=0;w.limit=0;w.quota=0;wv=1;
      @(posedge clk);if(!ready||rsp[4].ready)$fatal(1,"late revoke");
      @(negedge clk);wv=0;
      while(!rel[8])@(negedge clk);
      if(!idle||sent[4]!=1||returned[4]!=1||fault)$fatal(1,"revoked flight");
      req='0;
      w=old;wv=1;
      @(negedge clk);if(!fault)$fatal(1,"stale seq");
      // Keep the original directed latency budget separate from the new 104-bank sweep.
      if(c>990)$fatal(1,"legacy grant/revoke prefix exceeded 990 cycles");
    end
    restart();
    setup(5,0,0,0,1);setup(5,0,8,1,1);
    setup(2,1,64,0,1);setup(2,1,72,1,1);
    setup(3,1,40,0,1);
    begin_phase();
    // Revoke at the edge of grant delivery. A late grant is settled with zero.
    while(!dut.grant[5][26])@(negedge clk);
    req[13]='{1'b1,1'b0,7'd40,15'd1,256'd0};
    w.first=0;w.limit=0;w.quota=0;wv=1;
    @(posedge clk);if(!ready||rsp[13].ready)$fatal(1,"grant plus revoke");
    @(negedge clk);wv=0;
    req[5]='{1'b1,1'b0,7'd0,15'd1,256'd11};
    req[12]='{1'b1,1'b0,7'd64,15'd2,256'd0};
    @(negedge clk);req[5].bank=8;req[12].bank=72;
    while(!can_switch)@(negedge clk);
    if(sent[13] || fault || sent[5]!=2 || paired!=1 || returned[5]!=2 ||
       sent[12]!=2 || returned[12]!=2 || last_at[12]-first[12]!=16+T)
      $fatal(1,"coincident returns %d/%d pair=%d store=%d delay=%d",sent[5],returned[5],paired,sent[12],last_at[12]-first[12]);
    $display("NATIVE same_ctx=%0d Store_switch=%0d early_end=%0d",paired,last_at[12]-first[12],early_end);
    // A rejected cross-half switch must not change the local time origin.
    remote_clear=0;phase=3;begin_phase();
    if(!fault || dut.phase_q!=2)$fatal(1,"unilateral phase switch");
    phase=2;remote_clear=1;
    restart();
    setup(8,0,96,0,65);setup(8,1,96,0,65);
    begin_phase();
    req[8]='{1'b1,1'b0,7'd96,15'd1,256'd887};
    req[18]='{1'b1,1'b0,7'd96,15'd3,256'd0};
    while(!can_switch)@(negedge clk);
    if(sent[8]!=65 || sent[18]!=65 || first[18]>=last_at[8] || first[8]>=last_at[18] || fault)
      $fatal(1,"starvation %d/%d",sent[8],sent[18]);
    $display("NATIVE contended load=[%0d,%0d] store=[%0d,%0d]",first[8],last_at[8],first[18],last_at[18]);
    restart();
    setup(6,0,103,0,3);
    begin_phase();
    while(!busy[103])@(negedge clk);
    repeat(42)@(negedge clk);
    if(busy[103] || rel[12])$fatal(1,"idle probe held bank or released slot");
    req[6]='{1'b1,1'b0,7'd103,15'd2,256'd8};
    while(!busy[103])@(negedge clk);
    hold[103]=1;
    repeat(5)@(negedge clk);
    if(sent[6]!=4)$fatal(1,"stale grant after local hold");
    hold[103]=0;
    while(!rel[12])@(negedge clk);
    if(sent[6]!=7 || returned[6]!=7 || fault)$fatal(1,"resume");
    $display("NATIVE empty probe returned Bank103, delayed busy paused, reissued=3");
    restart();begin_phase();
    for(int b=0;b<104;b++)begin
      setup(9,0,b,0,1,8100);
      req[9]='{1'b1,1'b0,7'(b),15'(1024+b),256'(b+9)};
      while(!rel[18])@(negedge clk);
      if(returned[9]!=b+1 || fault)$fatal(1,"bad mapping b=%0d",b);
    end
    if(tested!=='1)$fatal(1,"bank coverage");
    $display("NATIVE sweep=%0d groups=13 renew=24",$countones(tested));
    $display("PASS DIST_NATIVE T=%0d double=%0d consecutive=%0d/%0d cutoff=%0d contenders=%0d/%0d",T,crossed,sent[1],sent[11],sent[2],sent[6],sent[19]);$finish;
  end
endmodule
