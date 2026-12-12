module lpu_miu_csr import lpu_miu_cfg_pkg::*; #(
  parameter int M=MIU_AXI_PORTS,parameter bit ARM=ENABLE_SOC_ARM_CTRL,
  localparam int NI=ni(M), N=NI+nd(M)+2
)(
  input logic clk_i,rst_ni,
  input logic awvalid,wvalid,bready,arvalid,rready,input logic [15:0] awaddr,araddr,
  input logic [31:0] wdata,input logic [3:0] wstrb,
  output logic awready,wready,bvalid,arready,rvalid,output logic [1:0] bresp,rresp,
  output logic [31:0] rdata,
  input logic [M-1:0] isolated,rd_fire,wr_fire,input logic [31:0] i_pending_bytes,input logic i_wait,
  output logic [M-1:0] i_mask,d_mask,output logic striped,output logic [1:0] stripe_size,
  output logic [N-1:0] pending,output logic [N-1:0][63:0] desc_addr,
  input logic [N-1:0] fetched,completed,failed,
  output logic wx,output logic [15:0] wwa,wra,output logic [31:0] wwd,input logic wwbad,wrbad,input logic [31:0] wrd,
  input lpu_program_load_pkg::fault_t first_fault,
  input logic start_ready,prog_running,prog_done,prog_quiet,
  output logic prog_start,prog_reset,rings_idle,irq,
  input logic q_enabled,input qin_t qfb,output qout_t qctl,
  input logic [63:0] events_set,output logic [63:0] events
);
  localparam bit [31:0] CAP={2'b00,ARM,1'b0,4'd1,4'(waves(M)),4'(NI),
                              4'(nd(M)),4'(M-md0(M)),4'(md0(M)),4'(M)};
  logic [31:0] irq_mask,irq_pending,raised;
  always_comb begin
    raised='0;raised[24]=q_enabled&&qfb.fault;
    for(int i=0;i<N;i++)if(completed[i]&&failed[i])
      raised[i<NI?i:i<NI+M?8+i-NI:16+i-NI-M]=1;
  end
  assign irq=|(irq_pending&irq_mask);
  mode_t mode;logic auto_boot,override_mask;
  logic [M-1:0] custom_i,custom_d,stage_i,stage_d;logic [31:0] hi,lo,pmu[8],wpmu[8];
  logic [N-1:0][63:0] base;
  logic [N-1:0][31:0] head,tail,cq,errors;logic [N-1:0][4:0] lg;
  logic have_a,have_w;logic [15:0] wa;logic [31:0] wd;logic [3:0] ws;
  assign wwa=wa;assign wra=araddr;assign wwd=wd;
  assign wx=have_a&&have_w&&wa[15:8]=='h28&&ws==15&&wa[1:0]==0;
  wire q_write=wa[15:8]=='h41,q_read=araddr[15:8]=='h41;
  logic qwbad,qrbad;logic [31:0] qrd;logic [63:0] released;
  lpu_miu_qctl_csr qs(.clk_i,.rst_ni,.enabled(q_enabled),.write_en(have_a&&have_w&&q_write&&ws==15&&wa[1:0]==0),
    .wa,.ra(araddr),.wd,.wbad(qwbad),.rbad(qrbad),.rd(qrd),.events,.release_event(released),.q(qctl),.fb(qfb));
  function automatic int ring(input logic [15:0] a);
    int s;s=int'(a[8:6]);
    if(a[11:9]!=0)return -1;
    case(a[15:12])
      1:return s<NI?s:-1;
      2:return s<M?NI+s:-1;
      3:return s<2?NI+M+s:-1;
      default:return -1;
    endcase
  endfunction
  always_comb begin rings_idle=1;for(int i=0;i<NI;i++)rings_idle&=tail[i]==cq[i];end
  for(genvar i=0;i<N;i++)begin
    localparam int SHIFT=(i>=NI&&i<NI+M)?6:5;
    assign pending[i]=head[i]!=tail[i];
    assign desc_addr[i]=base[i]+(64'(head[i]&((32'd1<<lg[i])-1))<<SHIFT);
  end
  if(!ARM)begin:g_adapt
    logic [$clog2(MIU_MAX_BURST_BEATS+1)-1:0] age;
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin auto_boot<=0;age<=0;end else begin
        if(!i_wait)age<=0;else if(age<MIU_MAX_BURST_BEATS)age<=age+1'b1;
        if(i_pending_bytes>hi||(i_wait&&age>=MIU_MAX_BURST_BEATS-1))auto_boot<=1;
        else if(!i_wait&&i_pending_bytes<=lo)auto_boot<=0;
      end
  end else assign auto_boot=0;
  always_comb begin
    for(int p=0;p<M;p++)begin
      d_mask[p]=override_mask?custom_d[p]:p<default_data_ports(M,mode==AUTO_MODE&&auto_boot?BOOT:mode);
      i_mask[p]=override_mask?custom_i[p]:!d_mask[p];
    end
  end
  assign awready=!have_a&&!bvalid;assign wready=!have_w&&!bvalid;
  assign arready=!rvalid||rready;
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      have_a<=0;have_w<=0;bvalid<=0;rvalid<=0;bresp<=0;rresp<=0;rdata<=0;
      prog_start<=0;prog_reset<=0;irq_mask<=0;irq_pending<=0;
      base<=0;head<=0;tail<=0;cq<=0;errors<=0;lg<=0;mode<=ARM ? STEADY : AUTO_MODE;override_mask<=0;
      custom_d<=M'((1<<md0(M))-1);custom_i<=~M'((1<<md0(M))-1);striped<=0;stripe_size<=0;
      stage_d<=M'((1<<md0(M))-1);stage_i<=~M'((1<<md0(M))-1);
      hi<=(M-md0(M))*2048;lo<=(M-md0(M))*512;events<=0;foreach(pmu[p])begin pmu[p]<=0;wpmu[p]<=0;end
    end else begin
      logic [63:0] set_sw,clear_sw;
      set_sw=0;clear_sw=0;prog_start<=0;prog_reset<=0;irq_pending<=irq_pending|raised;
      for(int p=0;p<M;p++)begin pmu[p]<=pmu[p]+rd_fire[p];wpmu[p]<=wpmu[p]+wr_fire[p];end
      for(int i=0;i<N;i++)begin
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
        else if(q_write)bresp<=qwbad?2:0;
        else if(wa[15:12] inside {1,2,3})begin
          if(i>=0)begin
            idle=tail[i]==head[i]&&cq[i]==head[i];
            case(wa[5:0])
              0:if(idle && (wd & ((i>=NI&&i<NI+M)?63:31))==0)base[i][31:0]<=wd;else bresp<=2;
              4:if(idle)base[i][63:32]<=wd;else bresp<=2;
              8:if(idle&&wd inside {[1:16]})lg[i]<=wd[4:0];else bresp<=2;
              16:if((i>=NI||(!prog_running&&!prog_start&&!prog_done))&&lg[i]!=0 && wd-tail[i]<=((32'd1<<lg[i])-(tail[i]-head[i])) &&
                  base[i]<=64'hffff_ffff_ffff_ffff-((64'd1<<lg[i])*((i>=NI&&i<NI+M)?64:32)-1))
                   tail[i]<=wd;else bresp<=2;
              40:if(idle&&wd==1)begin head[i]<=0;tail[i]<=0;cq[i]<=0;errors[i]<=0;end else bresp<=2;
              default:bresp<=2;
            endcase
          end // inactive ABI slots are RAZ/WI
        end else case(wa)
          'h4:if(wd[2:0]<=AUTO_MODE&&!(ARM&&wd[2:0]==AUTO_MODE)&&
                  (!wd[8]||((stage_i&stage_d)=='0&&(stage_i|stage_d)=='1)))begin
                   mode<=mode_t'(wd[2:0]);override_mask<=wd[8];custom_i<=stage_i;custom_d<=stage_d;
                 end else bresp<=2;
          'h8:stage_i<=wd[M-1:0];'hc:stage_d<=wd[M-1:0];
          'h10:if(wd[2:1]<3)begin striped<=wd[0];stripe_size<=wd[2:1];end else bresp<=2;
          'h14:if(wd>lo)hi<=wd;else bresp<=2;'h18:if(wd<hi)lo<=wd;else bresp<=2;
          'h20:if(wd==1&&start_ready)prog_start<=1;else if(wd==2&&prog_quiet&&!prog_running)prog_reset<=1;else bresp<=2;
          'h4000:set_sw[31:0]=wd;'h4004:set_sw[63:32]=wd;
          'h4010:irq_mask<=wd;'h4014:irq_pending<=(irq_pending&~wd)|raised;
          'h4008:clear_sw[31:0]=wd;'h400c:clear_sw[63:32]=wd;
          default:if(!(wa inside {['h100:'h13c]}))bresp<=2;
        endcase
      end
      events<=(events&~clear_sw)|set_sw|events_set|released;
      // Segment events are hardware-owned levels; software cannot forge READY/DONE.
      events[63:62]<=prog_reset?2'b0:{prog_done,start_ready};
      if(arvalid&&arready)begin
        int i; i=ring(araddr);rvalid<=1;rresp<=0;rdata<=0;
        if(araddr[1:0]!=0)rresp<=2;
        else if(araddr[15:8]=='h28)begin rresp<=wrbad?2:0;rdata<=wrd;end
        else if(q_read)begin rresp<=qrbad?2:0;rdata<=qrd;end
        else if(araddr[15:12] inside {1,2,3})begin
          if(i>=0)case(araddr[5:0])
            0:rdata<=base[i][31:0];4:rdata<=base[i][63:32];8:rdata<=lg[i];12:rdata<=head[i];
            16:rdata<=tail[i];20:rdata<=cq[i];24:rdata<=errors[i];
            default:rresp<=2;
          endcase
        end else case(araddr)
          0:rdata<=CAP;4:rdata<={23'b0,override_mask,5'b0,mode};8:rdata<=i_mask;12:rdata<=d_mask;
          16:rdata<={29'b0,stripe_size,striped};20:rdata<=hi;24:rdata<=lo;28:rdata<=isolated;
          'h24:rdata<={28'd0,first_fault.valid,prog_done,prog_running,start_ready};
          'h28:rdata<={first_fault.valid,9'd0,first_fault.kind,first_fault.queue_id,4'd0,first_fault.code};
          'h4010:rdata<=irq_mask;'h4014:rdata<=irq_pending;
          'h4000:rdata<=events[31:0];'h4004:rdata<=events[63:32];
          default:if(araddr inside {['h100:'h11c]})rdata<=pmu[araddr[4:2]];
            else if(araddr inside {['h120:'h13c]})rdata<=wpmu[araddr[4:2]];else rresp<=2;
        endcase
      end
    end
  end
endmodule
