`timescale 1ns/1ps
module i_loader_tb import lpu_program_load_pkg::*,lpu_dma_abi_pkg::*; ;
  localparam int LANES=4,A='h1000,B='h2013,Q='h4003,NA=128,NB=17,NQ=3;
  bit clk,rst,clear;
  always #1 clk=!clk;
  logic [3:0] valid,consume,completed,failed,av,ar,rv,rr,v,ready,idle,route_fault,ov,orr;
  logic [3:0] qwrite,qlast,qready,qerr,iso;
  logic [3:0][7:0] qid,retire;
  logic [3:0][8:0] qaddr;
  logic [3:0][95:0] qdata;
  logic [1:0] vxv;
  logic [207:0] bv,br;
  logic [63:0] events;
  logic [3:0][63:0] sigs;
  i_desc_t cmd[LANES];
  rd_req_t req[LANES];rd_rsp_t rsp[LANES];
  record_t [3:0] records,outer;
  record_t [27:0] region;record_t [1:0] vx;
  ack_t [3:0][8:0] ack,feedback;
  fault_t first;
  wire quiet,complete,waiting;
  wire [31:0] pending;
  lpu_program_load_system loadsys(.clk_i(clk),.rst_ni(rst),.clear_i(clear),
    .cmd_valid(valid),.cmd_bad('0),.cmd,.consume,.completed,.failed,.events,.signal_evt(sigs),
    .av,.ar,.a(req),.rv,.rr,.r(rsp),.valid_o(v),.ready_i(ready),.rec_o(records),
    .chain_idle(idle),.route_fault,.rings_idle(valid==0),.sink_fault('0),.ack_i(feedback),
    .retire_id(retire),.isolated_o(iso),.i_pending_bytes_o(pending),.i_wait_o(waiting),
    .program_load_complete_o(complete),.quiescent_o(quiet),.first_fault_o(first));
  lpu_program_distribute_system route(.clk_i(clk),.rst_ni(rst),.clear_i(clear),
    .valid_i(v),.ready_o(ready),.rec_i(records),.bank_valid_o(bv),.bank_ready_i(br),.region_o(region),
    .outer_valid_o(ov),.outer_ready_i(orr),.outer_o(outer),.vx_valid_o(vxv),.vx_ready_i('1),
    .vx_o(vx),.idle_o(idle),.fault_o(route_fault),.ack_o(ack),.qwrite,.qready,.qid,.qaddr,.qdata,.qlast,.qerr);

  // Ordered same-ID DRAM, deliberately slow initial response.
  int cycle,mode,head,tail,beat;
  int first_last,ar2,arb,ca,cb,cq,pa,pb,last_a,first_b,last_issue,first_issue_b,retired;
  rd_req_t queue[16],held;
  bit stalled;
  function automatic byte pattern(input int p);return 8'(p^(p>>5)^(p>>11));endfunction
  always_comb begin
    feedback=ack;
    if(mode==3&&ack[0][7].valid)feedback[0][6]=ack[0][7];
    if(mode==9&&ack[0][7].last)feedback[0][7].valid=0;
    ar=(cycle inside {[4:7]})?0:'1;
    rv=0;rv[0]=(head<tail&&cycle>=30);
    foreach(rsp[i])rsp[i]='0;
    if(rv[0])begin
      for(int j=0;j<32;j++)rsp[0].data[8*j+:8]=pattern(int'(queue[head].addr)+32*beat+j);
      rsp[0].last=beat==queue[head].len||mode==4;
      rsp[0].resp=((mode==2&&beat==5)||(mode==8&&head==2&&beat==0))?2:0;
    end
    br='1;orr='1;
    if(mode==1)begin br={208{cycle%7!=1}};orr={4{cycle%5!=0}};end
    qready={4{cycle%3!=1}};qerr=mode==5?'1:'0;
  end
  always @(posedge clk)begin
    if(!rst)begin
      cycle<=0;head<=0;tail<=0;beat<=0;stalled<=0;
      ca<=0;cb<=0;cq<=0;pa<=0;pb<=0;retired<=0;
      ar2<=0;arb<=0;first_last<=0;last_a<=0;first_b<=0;last_issue<=0;first_issue_b<=0;
    end else begin
      cycle<=cycle+1;
      if(cycle>1000)$fatal(1,"timeout mode=%0d AR=%0d R=%0d count=%0d,%0d,%0d fault=%h",mode,tail,head,ca,cb,cq,first);
      if(mode<2&&first.valid)$fatal(1,"fault %h",first);
      if(stalled&&(!av[0]||held!==req[0]))$fatal(1,"unstable AR");
      held<=req[0];stalled<=av[0]&&!ar[0];
      if(av[0]&&ar[0])begin
        if(req[0].addr[4:0]||req[0].len>=32||req[0].addr[11:0]+32*(int'(req[0].len)+1)>4096)$fatal(1,"AR geometry");
        if(req[0].addr==A+1024)ar2<=cycle;
        if(req[0].addr==(B&~31))begin
          arb<=cycle;
          if(mode==1&&!events[2])$fatal(1,"B passed its dependency");
        end
        queue[tail]<=req[0];tail<=tail+1;
      end
      if(rv[0]&&rr[0])begin
        if(rsp[0].last)begin
          head<=head+1;beat<=0;
          if(!head)first_last<=cycle;
        end else beat<=beat+1;
      end
      if(v[0]&&ready[0]&&!records[0].prime)begin
        if(records[0].dest[11:8]==PROGRAM_TARGET_MXM_LOAD)last_issue<=cycle;
        if(records[0].dest[11:8]==PROGRAM_TARGET_MEM&&!first_issue_b)first_issue_b<=cycle;
      end
      if(ov[0]&&orr[0])begin
        if(outer[0].prime)begin
          if(ca!=NA||pa)$fatal(1,"invalid PRIME A");
          pa<=pa+1;
        end else begin
          if(outer[0].addr!=ca||outer[0].last!=(ca==NA-1)||outer[0].strb!=15)$fatal(1,"A metadata");
          if(mode==0&&ca&&last_a+1!=cycle)$fatal(1,"long stream bubble A");
          for(int j=0;j<16;j++)if(outer[0].data[j*8+:8]!==pattern(A+ca*16+j))$fatal(1,"A data %0d",ca);
          last_a<=cycle;ca<=ca+1;
        end
      end
      if(bv[0]&&br[0])begin
        if(region[0].prime)begin
          if(cb!=NB||pb)$fatal(1,"invalid PRIME B");
          pb<=pb+1;
        end else begin
          if(region[0].addr!=cb||region[0].last!=(cb==NB-1)||region[0].strb!=7)$fatal(1,"B metadata");
          for(int j=0;j<12;j++)if(region[0].data[j*8+:8]!==pattern(B+cb*12+j))$fatal(1,"B data %0d",cb);
          if(!cb)first_b<=cycle;
          cb<=cb+1;
        end
      end
      if(qwrite[0]&&qready[0]&&!qerr[0])begin
        if(qid[0]!=20||qaddr[0]!=11+cq||qlast[0]!=(cq==NQ-1))$fatal(1,"Q metadata");
        for(int j=0;j<12;j++)if(qdata[0][j*8+:8]!==pattern(Q+cq*12+j))$fatal(1,"Q data %0d",cq);
        cq<=cq+1;
      end
      if(completed[0])begin
        if(mode<2)begin
          if(failed[0]||(retired==0&&!pa)||(retired==1&&!pb)||(retired==2&&cq!=NQ))$fatal(1,"premature success");
          if(retired<3&&(retire[0]!=8'h82+retired||sigs[0]!=(64'd4<<retired)))$fatal(1,"wrong completion");
        end else if(!failed[0]||sigs[0])$fatal(1,"published failed image");
        retired<=retired+1;
      end
    end
  end
  task automatic issue(input int kind,base,addr,n,dep,sig,opcode);
    cmd[0]='0;cmd[0].kind=kind;cmd[0].base=base;cmd[0].addr=addr;cmd[0].words=n;
    cmd[0].queue_id=kind==9?20:0;cmd[0].dep_id=dep;cmd[0].signal_id=sig;
    cmd[0].fmt128=kind==1;cmd[0].bytes=(kind==1?16:12)*n;cmd[0].opcode=opcode;valid=1;
    do @(posedge clk);while(!consume[0]);
    @(negedge clk);valid=0;
  endtask
  task automatic init(input int scenario);
    rst=0;mode=scenario;events=0;valid=0;clear=0;
    foreach(cmd[i])cmd[i]='0;
    repeat(4)@(negedge clk);rst=1;
  endtask
  initial begin
    for(int j=0;j<2;j++)begin
      init(j);
      issue(1,0,A,NA,0,'h82,0);
      fork
        issue(0,0,B,NB,j==1?'h82:0,'h83,0);
        begin if(j==1)begin wait(retired==1);@(negedge clk);events[2]=1;end end
      join
      issue(9,11,Q,NQ,0,'h84,LOAD_QCTL);
      issue(0,0,0,0,0,0,END_PROGRAM);
      wait(complete);@(negedge clk);
      if(retired!=4||!quiet||pending||first.valid||!pa||!pb||cq!=NQ)$fatal(1,"incomplete");
      if(!ar2||ar2>=first_last||!arb||!last_a||!first_b)$fatal(1,"no outstanding reads");
      if(j==0&&(arb>=last_a||first_issue_b!=last_issue+1))$fatal(1,"handoff %0d -> %0d",last_issue,first_issue_b);
      if(j==1&&arb<=last_a)$fatal(1,"dependency");
      $display("mode=%0d AR2=%0d RLAST1=%0d AR_B=%0d A_tail=%0d B_start=%0d A_commit=%0d B_commit0=%0d CQ=%0d end=%0d",
                j,ar2,first_last,arb,last_issue,first_issue_b,last_a,first_b,retired,cycle);
    end
    for(int j=2;j<=9;j++)begin
      init(j);
      if(j>=5&&j<=7)issue(9,11,Q,j==7?17:NQ,0,'h84,j==6?0:LOAD_QCTL);
      else issue(1,0,A,NA,0,'h82,0);
      if(j==8)issue(0,0,B,NB,0,'h83,0);
      wait(first.valid);@(negedge clk);
      if(j==4)begin if(!iso[0])$fatal(1,"missing isolation");end
      else begin
        wait(quiet);@(negedge clk);
        if(complete||retired!=(j==8?2:1)||pa||pb||cq||((j==6||j==7)&&tail))$fatal(1,"fault recovery");
        if(j==8&&(first.kind!=PROGRAM_TARGET_MEM||first.code!=PROGRAM_FAULT_DMA_RESPONSE))
          $fatal(1,"B response attributed to A");
        if(head!=tail)$fatal(1,"undrained");
      end
      $display("fault_mode=%0d code=%0d isolated=%0d AR=%0d RLAST=%0d CQ=%0d",j,first.code,iso[0],tail,head,retired);
    end
    $display("PASS I_LOADER mixed96_128 O8 RX128 physical_ack QCTL dependency faults");
    $finish;
  end
endmodule
