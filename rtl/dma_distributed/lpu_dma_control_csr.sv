// Fixed geometry; ring and direct submissions share the same monotonic CQ.
module lpu_dma_control_csr import lpu_dma_abi_pkg::*; #(
  parameter bit ARM=ENABLE_SOC_ARM_CTRL,ENABLE_I_REARM_PUSH=1'b0,localparam int NI=4,M=16,N=24
)(
  input logic clk_i,rst_ni,
  input logic awvalid,wvalid,bready,arvalid,rready,input logic [15:0] awaddr,araddr,
  input logic [31:0] wdata,input logic [3:0] wstrb,
  output logic awready,wready,bvalid,arready,rvalid,output logic [1:0] bresp,rresp,
  output logic [31:0] rdata,
  input logic [19:0] isolated,rd_fire,wr_fire,
  input logic [23:0] take,input logic [23:0][7:0] dep,signal_num,retire_id,
  input logic [1:0] page_free,input logic page_watch,output wire [1:0] page_credit,
  output logic [23:0] allow,reject,output logic [63:0] offered,output logic dep_fault,
  input logic [23:0] reserve,output wire [23:0] push_room,
  input logic [2:0] tcm_fault,input logic [1:0] native_fault,
  output logic [N-1:0] pending,output logic [N-1:0][63:0] desc_addr,
  input logic [N-1:0] fetched,completed,failed,
  output logic wx,output logic [15:0] wwa,wra,output logic [31:0] wwd,input logic wwbad,wrbad,input logic [31:0] wrd,
  input lpu_program_load_pkg::fault_t first_fault,
  input logic start_ready,prog_running,prog_done,prog_quiet,
  output logic prog_start,prog_reset,rings_idle,irq,
  input logic q_enabled,input qin_t qfb,output qout_t qctl,
  input logic [63:0] events_set,output logic [63:0] events
);
  localparam bit [31:0] CAP={2'b00,ARM,5'd3,8'd4,8'd16,8'd4};
  logic [31:0] deadline;
  logic [N-1:0][31:0] age;
  logic [N-1:0] direct;
  logic [31:0] irq_mask,irq_pending,raised;
  always_comb begin
    raised='0;raised[24]=q_enabled&&qfb.fault;
    raised[25]=|isolated;raised[26]=|native_fault;raised[27]=|tcm_fault;raised[29]=dep_fault;
    for(int i=0;i<N;i++)begin
      raised[i]=completed[i]&&failed[i];
      if(deadline!=0 && age[i]>=deadline)raised[28]=1;
    end
  end
  assign irq=|(irq_pending&irq_mask);
  logic [31:0] pmu[20],wpmu[20];
  logic [N-1:0][63:0] base;
  logic [N-1:0][31:0] head,tail,cq,errors;logic [N-1:0][4:0] lg;
  logic have_a,have_w;logic [15:0] wa;logic [31:0] wd;logic [3:0] ws;
  assign wwa=wa;assign wra=araddr;assign wwd=wd;
  assign wx=have_a&&have_w&&wa[15:8]=='h28&&ws==15&&wa[1:0]==0;
  wire q_write=wa[15:8]=='h41,q_read=araddr[15:8]=='h41;
  wire dep_wbad,dep_rbad;
  wire [31:0] dep_rd;
  lpu_dma_dependency_tracker dependencies(.clk_i,.rst_ni,.wa,.ra(araddr),.wd,
    .write_i(have_a&&have_w&&wa[15:8]=='h42&&ws==15&&wa[1:0]==0),
    .quiet_i(tail==cq&&!(|reserve)&&!prog_running&&!prog_start&&!page_watch&&!(|page_free)),
    .wbad(dep_wbad),.rbad(dep_rbad),.rd(dep_rd),.take,.complete(completed),.failed,
    .dep,.signal_num,.retire_id,.page_free,.page_credit,.compat(events),.allow,.reject,.offered,.fault(dep_fault));
  logic qwbad,qrbad;logic [31:0] qrd;logic [63:0] released;
  lpu_qctl_config_csr qs(.clk_i,.rst_ni,.enabled(q_enabled),.write_en(have_a&&have_w&&q_write&&ws==15&&wa[1:0]==0),
    .running(prog_running||prog_start),.quiescent(tail==cq&&!(|reserve)),
    .wa,.ra(araddr),.wd,.wbad(qwbad),.rbad(qrbad),.rd(qrd),.events,.release_event(released),.q(qctl),.fb(qfb));
  function automatic int ring(input logic [15:0] a);
    int s;s=int'(a[9:6]);
    if(a[11:10]!=0)return -1;
    case(a[15:12])
      1:return s<NI?s:-1;
      2:return s<M?NI+s:-1;
      3:return s<4?NI+M+s:-1;
      default:return -1;
    endcase
  endfunction
  always_comb begin rings_idle=1;for(int i=0;i<NI;i++)rings_idle&=tail[i]==cq[i];end
  // Sample on the CSR decision edge. prog_reset certifies an accepted
  // explicit clear with prog_quiet; quiet itself drops during clear.
  // Only the registered ingress FIFO accepts data on that edge. It is
  // not cleared by prog_reset; the single-slot I loader cannot consume
  // until the next cycle. No early ring tail, implicit clear or RUN load.
  logic clean_done_q;
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)clean_done_q<=0;
    else clean_done_q<=ENABLE_I_REARM_PUSH && prog_done && !first_fault.valid &&
      !dep_fault && !(|tcm_fault) && !(|native_fault) && !(|isolated[NI-1:0]) &&
      (!q_enabled || (!qfb.fault && !(|qfb.active) && !qctl.run && !qctl.load_mode));
  wire rearm_push=ENABLE_I_REARM_PUSH && prog_reset && prog_done && clean_done_q;
  wire i_push_open=!prog_running&&!prog_start&&((!prog_done&&!prog_reset)||rearm_push);
  for(genvar i=0;i<N;i++)begin
    localparam int SHIFT=(i>=NI&&i<NI+M)?6:5;
    wire stopped=i<20?isolated[i]:1'b0;
    assign push_room[i]=!stopped&&(direct[i]||tail[i]==cq[i]) && (tail[i]-cq[i]<8) &&
      (i>=NI||i_push_open) &&
      !(have_a&&have_w&&(ring(wa)==i || wa=='h20));
    assign pending[i]=head[i]!=tail[i];
    assign desc_addr[i]=base[i]+(64'(head[i]&((32'd1<<lg[i])-1))<<SHIFT);
  end
  assign awready=!have_a&&!bvalid;assign wready=!have_w&&!bvalid;
  assign arready=!rvalid||rready;
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      have_a<=0;have_w<=0;bvalid<=0;rvalid<=0;bresp<=0;rresp<=0;rdata<=0;
      prog_start<=0;prog_reset<=0;irq_mask<=0;irq_pending<=0;
      base<=0;head<=0;tail<=0;cq<=0;errors<=0;lg<=0;direct<=0;age<=0;deadline<=0;
      events<=0;foreach(pmu[p])begin pmu[p]<=0;wpmu[p]<=0;end
    end else begin
      logic [63:0] set_sw,clear_sw;
      set_sw=0;clear_sw=0;prog_start<=0;prog_reset<=0;irq_pending<=irq_pending|raised;
      for(int p=0;p<20;p++)begin pmu[p]<=pmu[p]+rd_fire[p];wpmu[p]<=wpmu[p]+wr_fire[p];end
      for(int i=0;i<N;i++)begin
        if(cq[i]==tail[i]||completed[i])age[i]<=0;else if(age[i]!='1)age[i]<=age[i]+1'b1;
        if(reserve[i])begin direct[i]<=1;tail[i]<=tail[i]+1;head[i]<=head[i]+1;end
        else if(completed[i]&&cq[i]+1==tail[i])direct[i]<=0;
        if(fetched[i]) head[i]<=head[i]+1;
        if(completed[i])begin cq[i]<=cq[i]+1;if(failed[i])errors[i]<=errors[i]+1;end
      end
      if(bvalid&&bready)bvalid<=0;
      if(rvalid&&rready)rvalid<=0;
      if(awvalid&&awready)begin have_a<=1;wa<=awaddr;end
      if(wvalid&&wready)begin have_w<=1;ws<=wstrb;wd<=wdata;end
      if(have_a&&have_w)begin
        int i;logic idle; i=ring(wa);idle=0;
        have_a<=0;have_w<=0;bvalid<=1;bresp<=0;
        if(ws!=4'hf||wa[1:0]!=0)bresp<=2;
        else if(wa[15:8]=='h28)bresp<=wwbad?2:0;
        else if(wa[15:8]=='h42)bresp<=dep_wbad?2:0;
        else if(q_write)bresp<=qwbad?2:0;
        else if(wa[15:12] inside {1,2,3})begin
          if(i>=0)begin
            idle=tail[i]==head[i]&&cq[i]==head[i];
            case(wa[5:0])
              0:if(idle && (wd & ((i>=NI&&i<NI+M)?63:31))==0)base[i][31:0]<=wd;else bresp<=2;
              4:if(idle)base[i][63:32]<=wd;else bresp<=2;
              8:if(idle&&wd inside {[1:16]})lg[i]<=wd[4:0];else bresp<=2;
              16:if((i>=20||!isolated[i])&&!direct[i]&&(i>=NI||(!prog_running&&!prog_start&&!prog_done))&&lg[i]!=0 && wd-tail[i]<=((32'd1<<lg[i])-(tail[i]-cq[i])) &&
                  base[i]<=64'hffff_ffff_ffff_ffff-((64'd1<<lg[i])*((i>=NI&&i<NI+M)?64:32)-1))
                   tail[i]<=wd;else bresp<=2;
              40:if(idle&&wd==1)begin head[i]<=0;tail[i]<=0;cq[i]<=0;errors[i]<=0;end else bresp<=2;
              default:bresp<=2;
            endcase
          end else bresp<=2;
        end else case(wa)
          'h30:deadline<=wd;
          'h20:if(wd==1&&start_ready)prog_start<=1;else if(wd==2&&prog_quiet&&!prog_running)prog_reset<=1;else bresp<=2;
          'h4000:set_sw[31:0]=wd;'h4004:set_sw[63:32]=wd;
          'h4010:irq_mask<=wd;'h4014:irq_pending<=(irq_pending&~wd)|raised;
          'h4008:clear_sw[31:0]=wd;'h400c:clear_sw[63:32]=wd;
          default:bresp<=2;
        endcase
      end
      events<=(events&~clear_sw)|set_sw|events_set|released;
      // Segment events are hardware-owned levels; software cannot forge READY/DONE.
      events[63:62]<=prog_reset?2'b0:{prog_done,start_ready};
      if(arvalid&&arready)begin
        int i; i=ring(araddr);rvalid<=1;rresp<=0;rdata<=0;
        if(araddr[1:0]!=0)rresp<=2;
        else if(araddr[15:8]=='h28)begin rresp<=wrbad?2:0;rdata<=wrd;end
        else if(araddr[15:8]=='h42)begin rresp<=dep_rbad?2:0;rdata<=dep_rd;end
        else if(q_read)begin rresp<=qrbad?2:0;rdata<=qrd;end
        else if(araddr[15:12] inside {1,2,3})begin
          if(i>=0)case(araddr[5:0])
            0:rdata<=base[i][31:0];4:rdata<=base[i][63:32];8:rdata<=lg[i];12:rdata<=head[i];
            16:rdata<=tail[i];20:rdata<=cq[i];24:rdata<=errors[i];28:rdata<=age[i];
            default:rresp<=2;
          endcase else rresp<=2;
        end else case(araddr)
          0:rdata<=CAP;28:rdata<={7'b0,native_fault,tcm_fault,isolated};
          'h30:rdata<=deadline;
          'h24:rdata<={28'd0,first_fault.valid,prog_done,prog_running,start_ready};
          'h28:rdata<={first_fault.valid,9'd0,first_fault.kind,first_fault.queue_id,4'd0,first_fault.code};
          'h4010:rdata<=irq_mask;'h4014:rdata<=irq_pending;
          'h4000:rdata<=events[31:0];'h4004:rdata<=events[63:32];
          default:if(araddr inside {['h100:'h14c]})rdata<=pmu[araddr[6:2]];
            else if(araddr inside {['h180:'h1cc]})rdata<=wpmu[araddr[6:2]];else rresp<=2;
        endcase
      end
    end
  end
endmodule
