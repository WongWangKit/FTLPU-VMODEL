`timescale 1ns/1ps
module bparallel_relay_tb import lpu_program_load_pkg::*; #(parameter int M=6);
  localparam NI=lpu_miu_cfg_pkg::ni(M),IL=NI/2;
  bit clk,rst,clear;always #1 clk=~clk;
  logic [NI-1:0] v,ready,ov,orr,idle,fault;
  record_t [NI-1:0] r,o;record_t [7*NI-1:0] region;
  logic [207:0] bv,br;logic [IL-1:0] vv,vr;record_t [IL-1:0] vx;
  int ins[NI],outs[NI],cycle,full;bit streaming;
  lpu_program_distribute_system #(.M(M)) dut(.clk_i(clk),.rst_ni(rst),.clear_i(clear),
    .valid_i(v),.ready_o(ready),.rec_i(r),.bank_valid_o(bv),.bank_ready_i(br),.region_o(region),.qready('0),.qerr('0),
    .outer_valid_o(ov),.outer_ready_i(orr),.outer_o(o),.vx_valid_o(vv),.vx_ready_i(vr),.vx_o(vx),.idle_o(idle),.fault_o(fault));
  always @(posedge clk)if(rst&&streaming)begin
    cycle++;if(ov=='1)full++;
    if(fault||bv||vv)$fatal(1,"misroute during outer traffic");
    for(int i=0;i<NI;i++)begin
      if(v[i]&&ready[i])ins[i]++;
      if(ov[i]&&orr[i])begin
        if(o[i].data!==128'(i*100+outs[i])||o[i].addr!==17'(outs[i])||cycle<8)
          $fatal(1,"early, lost or reordered R6 record lane=%0d ordinal=%0d",i,outs[i]);
        outs[i]++;
      end
    end
  end
  initial begin
    v=0;r='0;orr=0;br='1;vr='1;repeat(3)@(negedge clk);rst=1;streaming=1;
    for(int t=0;t<80;t++)begin
      for(int i=0;i<NI;i++)begin v[i]=ins[i]<24;
        r[i]='{1'b0,{1'(i/IL),PROGRAM_TARGET_MXM_LOAD,8'(i%IL)},17'(ins[i]),4'hf,1'b0,128'(i*100+ins[i])};
        orr[i]=t>=20&&(t+i)%5!=0;
      end
      @(negedge clk);
      if(t==18)for(int i=0;i<NI;i++)if(ins[i]!=14||outs[i]!=0)$fatal(1,"expected 7x2 occupied stages");
    end
    foreach(outs[i])if(outs[i]!=24)$fatal(1,"missing outputs");
    if(full==0)$fatal(1,"no parallel R6 records");streaming=0;
    // Last two physical banks are in R6. Central queues bypass all seven stages.
    v='1;for(int i=0;i<NI;i++)r[i].dest={1'(i/IL),PROGRAM_TARGET_MEM,8'(102+i%IL)};
    @(negedge clk);v='0;repeat(6)@(negedge clk);
    for(int i=0;i<NI;i++)if(!bv[(i/IL)*104+102+i%IL]||region[7*i+6].dest!==r[i].dest)$fatal(1,"last bank");
    @(negedge clk);if(|idle)$fatal(1,"bank ACK in flight");
    @(negedge clk);if(!(&idle))$fatal(1,"bank not retired");
    for(int l=0;l<IL;l++)begin r[l].dest={1'b0,PROGRAM_TARGET_VXM,8'(l)};v[l]=1;end
    #0.1;if(vv!=='1||!( &idle)||bv||ov)$fatal(1,"central bypass");
    @(negedge clk);v='0;r[0].dest=IL==2?{1'b0,PROGRAM_TARGET_MEM,8'd1}:{1'b1,PROGRAM_TARGET_MEM,8'd0};v[0]=1;
    @(negedge clk);v=0;#0.1;if(fault!==NI'(1)||vv||bv||ov)$fatal(1,"wrong-owner isolate");
    $display("PASS B_PARALLEL M=%0d lanes=%0d ordered=%0d capacity_per_lane=14",M,NI,24*NI);$finish;
  end
endmodule
