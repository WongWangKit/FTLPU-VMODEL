`timescale 1ns/1ps
// Native four-tile numerical/calendar oracle from the single-AXI fixture,
// driven through the four I links and I descriptor TCM. No direct iMEM writes.
module native_chain_tb;
import lpu_program_load_pkg::*;
import lpu_dma_abi_pkg::*;
localparam PROBE_BYTES=32,RETURN_GROUPS=1,RETURN_EXTRA=RETURN_GROUPS-1,NI=4,IL=NI/2;
logic clk_i=0,rst_ni=0;always #1 clk_i=!clk_i;
lite_in_t ctl;lite_out_t cr;mc_out_t tx[5];mc_in_t rx[5];
wire [3:0] iarv,iarr,irv,irr;
ax_t ia[4];r_t ir[4];
wire [2:0] trq,trr,trv,trdy;
rd_req_t ta[3];rd_rsp_t tr[3];
mc_in_t din[16];lpu_dma_topology_pkg::window_t window[2];
for(genvar p=0;p<16;p++)assign din[p]='0;
for(genvar h=0;h<2;h++)assign window[h]='0;
// This service model has one table entry per RID. Backpressure a second
// request using the same RID until its predecessor has fully returned.
// Four payload ports and the descriptor port are physically independent.
for(genvar p=0;p<5;p++)begin:g_adapter
  logic live;
  wire offered,accept,receive,ready;
  ax_t addr;
  if(p<4)begin
    assign offered=iarv[p];assign addr=ia[p];assign ready=irr[p];
    assign iarr[p]=accept;assign irv[p]=receive;assign ir[p]=rx[p].r;
  end else begin
    assign offered=trq[0];assign ready=trr[0];
    assign addr='{ta[0].addr,8'b0,ta[0].len,3'd5,2'b01};
    assign trdy[0]=accept;assign trv[0]=receive;
    assign tr[0]='{rx[p].r.data,rx[p].r.resp,rx[p].r.last};
  end
  assign tx[p]='{arvalid:offered&&!live,rready:ready,ar:addr,default:'0};
  assign accept=!live&&rx[p].arready;
  assign receive=rx[p].rvalid;
  always @(posedge clk_i)begin
    if(!rst_ni)live<=0;
    else if(offered&&accept)live<=1;
    else if(receive&&ready)begin
      if(!live||rx[p].r.id!=0)$fatal(1,"unexpected DDR response port=%0d",p);
      if(rx[p].r.last)live<=0;
    end
  end
end
assign trdy[2:1]=0;assign trv[2:1]=0;assign tr[1]='0;assign tr[2]='0;
always @(posedge clk_i)if(rst_ni&&|trq[2:1])$fatal(1,"unexpected D/P descriptor");
logic [255:0] mem_east_edge_valid_i,mem_west_edge_valid_i;
logic [16383:0] mem_east_edge_data_i,mem_west_edge_data_i,mem_east_edge_data_o;
wire [255:0] mem_east_edge_valid_o;
logic lut_config_valid_i,lut_write_valid_i;
logic [1:0] lut_config_bank_i,lut_write_bank_i;logic [5:0] lut_write_address_i;
logic [15:0] lut_config_input_min_i,lut_config_segment_width_i,lut_write_k_i,lut_write_b_i;
logic [49:0] lut_write_log_i;
logic program_running_o;
lpu_top #(.PRODUCT_PROFILE(0),.T(4),.MEM_DEPTH_ROWS(32),.ACTIVE_MEM_COLUMNS(4),
 .PROGRAM_MEM_IMEM_DEPTH(16),.PROGRAM_MXM_IMEM_DEPTH(16),.PROGRAM_VXM_IMEM_DEPTH(32),
 .PROGRAM_ACTIVE_CONTEXTS(2),.MXM_ACCUMULATOR_BLOCK_COUNT(1)) dut(
 .clk_i,.rst_ni,.miu_ctrl_i(ctl),.miu_ctrl_o(cr),
 .i_arready_i(iarr),.i_rvalid_i(irv),.i_r_i(ir),.i_arvalid_o(iarv),.i_rready_o(irr),.i_ar_o(ia),
 .tcm_req_o(trq),.tcm_rready_o(trr),.tcm_addr_o(ta),.tcm_ready_i(trdy),.tcm_rvalid_i(trv),.tcm_rsp_i(tr),
 .d_axi_i(din),.push_valid_i('0),.push_lane_i('0),.push_data_i('0),
 .window_i(window),.window_valid_i('0),.phase_start_i('0),.generation_i('0),.phase_i('0),
 .peer_link_drained_i('1),.peer_rx_valid_i('0),.peer_tx_ready_i('0),.peer_rx_data_i('0),
 .qctl_sync_valid_i('0),.qctl_notify_ready_i('1),.qctl_mem_packet_retired_i('0),
 .lut_config_valid_i,.lut_config_bank_i,.lut_config_input_min_i,.lut_config_segment_width_i,
 .lut_write_valid_i,.lut_write_bank_i,.lut_write_address_i,.lut_write_k_i,.lut_write_b_i,.lut_write_log_i,
 .mem_east_edge_valid_i,.mem_east_edge_data_i,.mem_east_edge_valid_o,.mem_east_edge_data_o,
 .mem_west_edge_valid_i,.mem_west_edge_data_i,.program_running_o);
ddr4_dual_channel #(.M(5)) dram(.clk(clk_i),.rst_n(rst_ni),.req(tx),.rsp(rx),
 .inject_unknown('0),.poison(1'b0),.poison_b(1'b0),.poison_addr(64'b0),.rbytes(),.wbytes());
wire [31:0] program_schedule_cycle_o=dut.schedule_cycle;wire program_done_o=dut.prog_done;
localparam P=24,L=32,C=80,B=C+23,CAP=B+7,RUN=CAP+4-1;
logic [255:0] ddr[1024];int n[12],results=0,tail[NI];
task automatic event_at(input int k,cy,input logic [127:0] payload,input logic [31:0] aux=0);
 ddr[k*64+n[k]]={64'b0,aux,32'(cy),payload};n[k]++;
endtask

function automatic [255:0] macro_beat(input int k);
 int kind,pos,nb; logic [127:0] bits;
 kind=k==7?0:k==8?3:k==9?2:k==10?1:4;
 nb=lpu_mxm_isa_pkg::macro_native_bits(kind);
 bits=128'(ddr[k*64][159:128])<<3; // empty dictionary, absolute cycle, operand 0
 pos=3+32+lpu_mxm_isa_pkg::macro_operand_bits(kind)+2; // single run, compact template
 bits|=128'(ddr[k*64][127:0])<<pos;
 if(n[k]>1)begin bits|=128'(1)<<(pos+nb);bits|=128'(n[k]-1)<<(pos+nb+4);end
 if(k==9 && $test$plusargs("STREAM_MXM"))begin
   // Four contexts of eight consecutive issues. Two fit before START.
   // Dictionary[0] advances the absolute start by eight, leaving the operand fixed.
   bits=128'd1 | (128'd8<<3) | (128'(L)<<39) | (128'd1<<72) | (128'd3<<73) | (128'd1<<91) | (128'd7<<95);
   return {bits,128'h45};
 end
 return {bits,128'h15};
endfunction
function automatic logic [255:0] rotate_image();
 logic [95:0] body;body='0;
 body[3+:32]=CAP;body[37+:15]=15'(ddr[6*64][14:0]);
 return {64'd0,body,96'h17}; // stream format, singleton ROT, compact shape 0
endfunction
localparam int VXM_DISPATCH=RUN+RETURN_EXTRA-2; // dispatch+5 samples the MEM return
function automatic logic [255:0] vxm_pair_image(input bit tail);
 logic [53:0] ctl;
 ctl='0;ctl[3:0]=tail?0:4;ctl[6:4]=tail?0:4;ctl[9:7]=tail?1:4;
 ctl[12:11]=1;ctl[13]=tail;ctl[50:19]=1;
 // Compiled ISA has FP16/FP32 compute. NEG/BYPASS needs only the sign
 // bit of these normal 16-bit operands; keep the independent MXM BF16 oracle.
 return {64'b0,40'b0,ctl,2'b00,64'b0,30'(VXM_DISPATCH),2'b01};
endfunction

task automatic mmio(int a,logic [31:0] x);
 @(negedge clk_i);ctl.wa=a;ctl.av=1;do @(posedge clk_i);while(!cr.ar);
 @(negedge clk_i);ctl.av=0;ctl.data=x;ctl.wv=1;do @(posedge clk_i);while(!cr.wr);
 @(negedge clk_i);ctl.wv=0;do @(posedge clk_i);while(!cr.bv);
 if(cr.b!==0)$fatal(1,"CSR rejected %h",a);
endtask
task automatic post(input int l,input i_desc_t d);
 for(int b=0;b<32;b++)dram.put('h10000+'h1000*l+32*tail[l]+b,d[8*b+:8]);tail[l]++;
endtask
task automatic image(input int kind,idx,input bit wide,input logic [255:0] payload);
 i_desc_t d;int l;d='0;d.opcode=LOAD_IMEM;d.fmt128=wide;d.kind=kind;d.queue_id=idx;d.words=2;
 d.bytes=wide?32:24;d.addr='h410ff3+'h2000*kind+64*idx;
 for(int b=0;b<d.bytes;b++)dram.put(d.addr+b,payload[8*b+:8]);
 l=owner(IL,d.kind,d.queue_id);post(l,d);
endtask
localparam SXM_START=48,RAW_ISSUE_CYCLE=RETURN_EXTRA;
bit fifo_test,vector_probe,file_probe,bad_vector;
integer fifo_segments=0,fifo_issued=0,first_sample=-1,diag_returns=0;
integer raw_issues=0,raw_edges=0,raw_inputs=0,raw_outputs=0;
logic [15:0] vector_in[64],vector_gold[64]; logic [255:0] external_ddr[0:65535];
task automatic arm_rings(input bit run_now);
 for(int l=0;l<NI;l++)if(tail[l]!=0)begin
   i_desc_t e;e='0;e.hem=l/IL;e.opcode=END_PROGRAM;post(l,e);
   if(tail[l]>128)$fatal(1,"I-ring capacity exceeded");
   mmio('h1000+64*l,'h10000+'h1000*l);mmio('h1008+64*l,7);mmio('h1010+64*l,tail[l]);
 end
 wait(dut.start_ready||dut.first_fault.valid);
 if(run_now&&!dut.first_fault.valid) mmio('h20,1);
endtask
task automatic file_image(int kind,q,nb,wordbytes,base);
 i_desc_t d;int h,idx,l;h=kind==0?q/104:0;idx=kind==0?q%104:q;
 if(nb==0||nb%wordbytes!=0||!(wordbytes inside {12,16})||base<0||longint'(base)+nb>2097152)
   $fatal(1,"invalid compiler image geometry");
 d='0;d.opcode=LOAD_IMEM;d.kind=kind;d.queue_id=idx;d.hem=h;d.words=nb/wordbytes;
 d.bytes=nb;d.addr='h800000+base;d.fmt128=wordbytes==16;
 for(int b=0;b<nb;b++)dram.put(d.addr+b,external_ddr[(base+b)/32][8*((base+b)%32)+:8]);
 l=h*IL+owner(IL,d.kind,d.queue_id);post(l,d);
endtask
task automatic put_mem_image(input int plane);
   logic [1023:0] image;logic [31:0] native;
   int off,nb;off=96;image='0;image[31:0]=32'h27;
   off+=3;image[off+:32]=SXM_START+8+1;off+=32+dut.PACKED_MEM_ROW_BITS;
   for(int i=0;i<2;i++)begin
     off++;image[off]=1;off++;
     native=i==0?(32'd6|32'h100|((8+plane)<<3)):(32'd5|((18+plane)<<3));
     image[off+:32]=native;off+=32;
     image[off+:32]=PROBE_BYTES;off+=32;image[off+:32]=1;off+=32;
     image[off+:32]=1;off+=32;image[off+:32]=1;off+=32;
     image[off+:32]=1;off+=32;off+=32;image[off+:2]=1;off+=2;
     if(i==1)begin image[off+:6]=6'h3f;off+=6;image[off+:32]=2*PROBE_BYTES+8;off+=64;end
   end
   nb=(off+95)/96;
   for(int i=0;i<(12*nb+31)/32;i++)external_ddr[8*(1+plane)+i]=image[i*256+:256];
   file_image(0,(RETURN_GROUPS-1)*8+plane,12*nb,12,256*(1+plane));
endtask
task automatic external_case();
 int f,kind,q,nb,wb,mode,base;
 if(fifo_test)begin
   logic [95:0] body;
   // Actual DDR bytes (96-bit control + compact singleton); no private
   // iMEM writes or execution forces. Start late enough to fill SR from its port.
   body=0;body[3+:32]=SXM_START;
   body[37+:6]=4;body[43+:6]=40;body[49]=1;
   body[50+($clog2(PROBE_BYTES/8)<2?2:$clog2(PROBE_BYTES/8))+:2]=1;
   body[54+($clog2(PROBE_BYTES/8)<2?2:$clog2(PROBE_BYTES/8))+:11]=PROBE_BYTES/8-1;
   body[65+($clog2(PROBE_BYTES/8)<2?2:$clog2(PROBE_BYTES/8))+:8]=7;
   external_ddr[0]={64'd0,body,96'h17};
   file_image(5,0,24,12,0);
   if($test$plusargs("SXM_DIAGONAL"))begin put_mem_image(0);put_mem_image(1);end
   arm_rings(1);wait(program_done_o);@(negedge clk_i);
   if(fifo_issued!=PROBE_BYTES/8||fifo_segments!=2*PROBE_BYTES*(PROBE_BYTES/8)||
      ($test$plusargs("SXM_DIAGONAL")&&diag_returns!=fifo_segments))$fatal(1,"incomplete SXM transfer");
   $display("PASS native DDR-SXM segments=%0d diagonal_returns=%0d",fifo_segments,diag_returns);$finish;
 end else if(vector_probe)begin
   $readmemh("queues.hex",external_ddr,0,1);$readmemh("input.hex",vector_in);$readmemh("gold.hex",vector_gold);
   f=$fopen("queues.cfg","r");
   for(int i=0;i<2;i++)begin
     if(!f||$fscanf(f,"%d%d%d%d%d%d",kind,q,nb,wb,mode,base)!=6||kind!=4||q!=i||
        !(nb inside {12,24})||wb!=12||mode!=0||base!=32*i)$fatal(1,"expected two compiler queue descriptors");
     if(i==0&&bad_vector)external_ddr[0][(nb==24?96:0)+6]=1;
     file_image(kind,q,nb,wb,base);
   end
   $fclose(f);arm_rings(1);
   if(bad_vector)begin wait(dut.first_fault.valid);@(negedge clk_i);
     if(dut.first_fault.kind!=4||dut.first_fault.queue_id!=0||dut.first_fault.code!=PROGRAM_FAULT_COMMIT||
        dut.gen_vxm_execution.u_vxm_subsystem.queue_fault!==8'h01||dut.gen_vxm_execution.u_vxm_subsystem.execution_fault||
        program_running_o||program_schedule_cycle_o!=0||raw_issues||raw_outputs||program_done_o)$fatal(1,"bad operand accepted");
     $display("PASS illegal VXM operand rejected before START");$finish;
   end
   wait(program_done_o);@(negedge clk_i);
   if(raw_issues!=1||raw_inputs!=4||raw_outputs!=4||raw_edges!=4)$fatal(1,"incomplete compiler vector trace");
   $display("PASS compiler FP16 vector: 64 values checked at VXM and SRF");$finish;
 end else begin
   f=$fopen("queue.cfg","r");if(!f||$fscanf(f,"%d%d%d%d%d",kind,q,nb,wb,mode)!=5||
     kind!=4||wb!=12||mode!=0||nb<12||nb%12!=0)$fatal(1,"invalid remote queue descriptor");$fclose(f);
   $readmemh("queue.hex",external_ddr,0,(nb+31)/32-1);file_image(kind,q,nb,wb,0);arm_rings(0);
   if(dut.first_fault.valid||program_running_o)$fatal(1,"invalid admission");
   if(q==0)for(int i=0;i<nb/12;i++)for(int b=0;b<12;b++)if(
     dut.gen_vxm_execution.u_vxm_subsystem.gen_queue[0].u_frontend.u_imem.u_storage.memory_q[i][8*b+:8]!==
       external_ddr[(12*i+b)/32][8*((12*i+b)%32)+:8])$fatal(1,"iMEM mismatch");
   $display("PASS remote VXM queue accepted without starting partial workload");$finish;
 end
endtask
initial begin
 if($test$plusargs("PRODUCT_IMAGE")||
    $test$plusargs("PHASE_NATIVE")||$test$plusargs("FP32")||$test$plusargs("DROP_PLANE"))
   $fatal(1,"legacy fixture mode: not a native-chain pass; use the matching historical driver");
 ctl='0;ctl.strb=15;ctl.br=1;ctl.rr=1;foreach(n[k])n[k]=0;foreach(tail[l])tail[l]=0;
 // External-image cases do not configure the LUT. Keep both strobes
 // deasserted until an explicit write instead of driving X into VXM.
 lut_config_valid_i=0;lut_write_valid_i=0;
 repeat(4)@(negedge clk_i);rst_ni=1;
 fifo_test=$test$plusargs("SXM_FIFO");vector_probe=$test$plusargs("VXM_VECTOR");bad_vector=vector_probe&&$test$plusargs("BAD_VECTOR");
 file_probe=fifo_test||vector_probe||$test$plusargs("REMOTE_QUEUE");if(file_probe)external_case();
 event_at(7,L,0);event_at(8,P,0);for(int i=0;i<32;i++)event_at(9,L+i,0);
 event_at(10,C,8);event_at(11,B,4096);event_at(6,CAP,32+(32<<6)+(1<<12)+(1<<13));
 for(int f=0;f<4;f++)begin
   @(negedge clk_i);lut_config_valid_i=1;lut_config_bank_i=2'(f);
   lut_config_input_min_i=16'hbc00;lut_config_segment_width_i=16'h3c00;
   @(negedge clk_i);lut_config_valid_i=0;lut_write_valid_i=1;lut_write_bank_i=2'(f);
   lut_write_address_i=13;lut_write_k_i=16'h100+f;lut_write_b_i=16'h200+f;lut_write_log_i=50'h3123456789abc;
   @(negedge clk_i);lut_write_valid_i=0;
 end

 for(int q=0;q<2;q++)image(4,q,0,vxm_pair_image(1'(q)));
 image(6,0,0,rotate_image());
 for(int k=7;k<=11;k++)image(k==7?1:k==8?7:k==9?2:k==10?3:8,0,1,macro_beat(k));
 arm_rings(1);wait(program_done_o);@(negedge clk_i);
 if(results!=4)$fatal(1,"missing VXM vectors %d",results);
 $display("PASS native chain: CSR/DDR through five MXM queues, FIFO SXM, central VXM and opposite SRF");$finish;
end
function automatic logic [15:0] bf(input integer val);
 int e;begin e=$clog2(val+1)-1;return 16'(((127+e)<<7)+((val-(1<<e))*128/(1<<e)));end
endfunction

always @(negedge clk_i)begin
 mem_east_edge_valid_i='0;mem_west_edge_valid_i='0;mem_east_edge_data_i='0;mem_west_edge_data_i='0;
 if(fifo_test)begin
   if(program_running_o && program_schedule_cycle_o>0 && program_schedule_cycle_o<=SXM_START+PROBE_BYTES+4)
     for(int t=0;t<PROBE_BYTES/8;t++)for(int p=0;p<2;p++)begin
       mem_east_edge_valid_i[t*32+4+p]=1;
       for(int l=0;l<8;l++)
         mem_east_edge_data_i[(t*32+4+p)*64+8*l+:8]=8'(program_schedule_cycle_o-t+11*(8*t+l)+99*p);
     end
 end else if(vector_probe && program_running_o)begin
   for(int t=0;t<4;t++)if(program_schedule_cycle_o==2+t)for(int h=0;h<2;h++)for(int j=0;j<4;j++)begin
     mem_west_edge_valid_i[t*32+h*16+j]=1;
     for(int l=0;l<8;l++)mem_west_edge_data_i[(t*32+h*16+j)*64+8*l+:8]=vector_in[16*t+8*h+l][8*(j%2)+:8];
   end

 end else if(!file_probe&&program_running_o)for(int t=0;t<4;t++)begin
 int c,j; c=int'(program_schedule_cycle_o);j=c+17-(L+1+3*t);
 if(c+17==P+1+3*t)begin
 mem_east_edge_valid_i[t*32+1+:3]=7;mem_east_edge_data_i[(t*32+1)*64+:192]={64'd0,{8{8'h3f}},{8{8'h80}}};end
 if(j>=0&&j<32)begin mem_east_edge_valid_i[t*32]=1;mem_east_edge_data_i[t*2048+:64]={8{8'(32-j)}};end
 if(c+17==C+1+3*t)begin mem_east_edge_valid_i[t*32+4+:2]=3;mem_east_edge_data_i[(t*32+4)*64+:128]={{8{8'h3f}},{8{8'h80}}};end
 if(c==RUN+t)begin // companion operands for the two physical VXM halves
 for(int j=0;j<32;j++)if(j==2||j==3||(j>=16&&j<=19))mem_west_edge_valid_i[t*32+j]=1;
 end
 end
end
`define H dut.gen_hemisphere[0].u_half
`define V dut.gen_vxm_execution.u_vxm_subsystem.u_execution
`define M `H.gen_mxm[0].g_native.u_execution.u_core
for(genvar t=0;t<PROBE_BYTES/8;t++)for(genvar l=0;l<8;l++)begin:g_check_lut
  for(genvar f=0;f<3;f++)begin:g_other_luts
    localparam N=f==0?13:16;
    always @(posedge program_done_o)if(!file_probe)begin
      if(`V.gen_lut_tile[t].u_tile_lut.g_function[f].g_lane_sram[l].u_sram.coefficient_memory[13]!=={N'('h100+f),N'('h200+f)} ||
         !`V.tile_lut_configured[t*4+f] || `V.tile_lut_input_min[(t*4+f)*16+:16]!==16'hbc00 ||
         `V.tile_lut_segment_width[(t*4+f)*16+:16]!==16'h3c00)$fatal(1,"LUT bank=%0d tile=%0d lane=%0d",f,t,l);
    end
  end
  always @(posedge program_done_o)if(!file_probe)begin
    if(`V.gen_lut_tile[t].u_tile_lut.g_function[3].g_lane_sram[l].u_sram.coefficient_memory[13]!==50'h3123456789abc ||
       !`V.tile_lut_configured[t*4+3] || `V.tile_lut_input_min[(t*4+3)*16+:16]!==16'hbc00 ||
       `V.tile_lut_segment_width[(t*4+3)*16+:16]!==16'h3c00)$fatal(1,"LUT programming tile=%0d lane=%0d",t,l);
  end
end
always @(posedge clk_i)if(fifo_test && program_running_o)begin
  int c;c=program_schedule_cycle_o;
  if(dut.gen_hemisphere[0].u_half.launch[0])begin
    if(c!=SXM_START+8*fifo_issued || !`H.mem_east_valid[4])$fatal(1,"SXM issue without input");
    if(fifo_issued==0)first_sample=`H.mem_east_data[4*64+:8];
    fifo_issued++;
    if(first_sample!=SXM_START-16)$fatal(1,"wrong source SR phase %0d",first_sample);
  end
  for(int t=0;t<PROBE_BYTES/8;t++)for(int p=0;p<2;p++)begin
    int r;r=c-SXM_START-8-t;
    if(`H.sxm_west_valid[32*t+8+p] !== (r>=0&&r<PROBE_BYTES))$fatal(1,"top FIFO valid c%0d",c);
    if(r>=0 && r<PROBE_BYTES)begin
      for(int l=0;l<8;l++)if(`H.sxm_west_data[(32*t+8+p)*64+l*8+:8]!==8'(first_sample+8*(r/8)+l+11*(8*t+r%8)+99*p))
        $fatal(1,"top FIFO data c%0d t%0d lane%0d",c,t,l);
      fifo_segments++;
    end
  end
end

for(genvar p=0;p<2;p++)for(genvar t=0;t<PROBE_BYTES/8;t++)begin:g_fifo_mem_diag
  `define SXML dut.gen_hemisphere[0].u_half.u_mem_subsystem.u_native_mem.u_mem.gen_group[RETURN_GROUPS-1].u_group.gen_slice[0].u_slice.gen_bank[p].u_logical_bank.gen_leaf[t].u_leaf
  always @(posedge clk_i)if(fifo_test && $test$plusargs("SXM_DIAGONAL") && program_running_o)begin
    int r,physical;r=int'(program_schedule_cycle_o)-(SXM_START+2*PROBE_BYTES+17+t+1);
    if(`SXML.read_valid_o!==(r>=0 && r<PROBE_BYTES))$fatal(1,"diagonal read edge c%0d r%0d",program_schedule_cycle_o,r);
    if(r>=0 && r<PROBE_BYTES)begin
      physical=r/(PROBE_BYTES/8)*(PROBE_BYTES/8)+(r+t)%(PROBE_BYTES/8);
      for(int l=0;l<8;l++)begin
        if(`SXML.mem_array[physical][l*8+:8]!==8'(first_sample+8*(r/8)+l+11*(8*t+r%8)+99*p) ||
           `SXML.read_data_o[l*8+:8]!==8'(first_sample+8*(r/8)+l+11*(8*t+r%8)+99*p))
          $fatal(1,"diagonal row mismatch p%0d t%0d root%0d physical%0d",p,t,r,physical);
      end
    end
  end
  `undef SXML
end
always @(posedge clk_i)if(fifo_test && $test$plusargs("SXM_DIAGONAL") && program_running_o)
  diag_returns+=$countones(`H.u_mem_subsystem.u_native_mem.mem_producer_valid_o);
always @(posedge clk_i) if(file_probe && rst_ni)begin
 if(vector_probe && `V.global_issue_valid_i)begin
   if(`V.global_issue_instruction_i!==0 || !program_running_o || program_schedule_cycle_o!=RAW_ISSUE_CYCLE+2)$fatal(1,"unexpected raw global configuration");
   $display("VECTOR retained global config at dispatch+2: depth=2 FP16 streams, east input / west output");
 end
 if(bad_vector && (dut.prog_start || `V.global_issue_valid_i || |`V.local_issue_valid_i || |`V.produced_valid))
   $fatal(1,"unexpected START, configuration or output for unsupported operand");
 if(vector_probe && !bad_vector && program_running_o)begin
   int c; c=program_schedule_cycle_o;
   if(dut.gen_vxm_execution.u_vxm_subsystem.dispatch_valid!==((c==RAW_ISSUE_CYCLE)?8'h03:8'h00))$fatal(1,"raw dispatch C%0d",c);
   if(`V.local_issue_valid_i !== ((c==RAW_ISSUE_CYCLE+2)?8'h03:8'h00))$fatal(1,"VXM issue at %0d = %h",c,`V.local_issue_valid_i);
   if(c==RAW_ISSUE_CYCLE+2)begin
     if(`V.local_issue_instruction_i!==56'h4)$fatal(1,"decoded VXM ops");
     raw_issues++;$display("VECTOR issue cycle=%0d mask=03 head=NEG tail=BYPASS",c);
   end
   for(int t=0;t<4;t++)begin
     logic [31:0] sr,vo,edge_mask;
     sr=`H.mem_west_valid[t*32+:32];vo=`V.produced_valid[(4+t)*32+:32];edge_mask=mem_east_edge_valid_o[(4+t)*32+:32];
     if(sr!==((c==RAW_ISSUE_CYCLE+5+t)?32'hf000f:0) || vo!==((c==RAW_ISSUE_CYCLE+10+t)?32'h303:0) ||
        edge_mask!==((c==RAW_ISSUE_CYCLE+27+t)?32'h303:0) || `V.tile_stream_consumed[t*32+:32]!==sr)
       $fatal(1,"VXM timing C%0d tile%0d SRF=%h out=%h edge=%h",c,t,sr,vo,edge_mask);
     if(sr!=0)begin raw_inputs++;$display("VECTOR input cycle=%0d tile=%0d mask=%h",c,t,sr);end
     if(vo!=0)raw_outputs++;
     if(edge_mask!=0)raw_edges++;
     for(int h=0;h<2;h++)for(int l=0;l<8;l++)begin
       logic [15:0] value;int a;a=t*16+h*8+l;
       if(sr!=0)for(int j=0;j<4;j++)
         if(`H.mem_west_data[(t*32+h*16+j)*64+8*l+:8]!==vector_in[a][8*(j%2)+:8])$fatal(1,"SRF input C%0d index%0d",c,a);
       if(vo!=0 || edge_mask!=0)begin
         for(int b=0;b<2;b++)
           value[b*8+:8]=vo!=0?`V.produced_data[((4+t)*32+h*8+b)*64+8*l+:8]:
                               mem_east_edge_data_o[((4+t)*32+h*8+b)*64+8*l+:8];
         if(value!==vector_gold[a])$fatal(1,"CModel mismatch C%0d index%0d got=%h expected=%h",c,a,value,vector_gold[a]);
         $display("VECTOR %s C%0d tile=%0d half=%0d lane=%0d fp16=%h",vo!=0?"vxm":"srf",c,t,h,l,value);
       end
     end
   end
 end
end
// Golden SRF contents, independent of the DUT's interconnect or producer valids.
// bin is the edge on which the corresponding external input was supplied.
for(genvar h=0;h<2;h++)begin:check_hem_srf
 wire [4095:0] valid=dut.gen_hemisphere[h].u_half.u_mem_subsystem.u_native_mem.state_valid_o;
 wire [262143:0] data=dut.gen_hemisphere[h].u_half.u_mem_subsystem.u_native_mem.state_data_o;
 always @(posedge clk_i)if(!file_probe&&program_running_o)begin
  int c,idx,bin,shift;logic [31:0] mask; logic [63:0] segment; logic [15:0] value;
  c=int'(program_schedule_cycle_o);
  for(int dir=0;dir<2;dir++)for(int col=0;col<16;col++)for(int t=0;t<4;t++)begin
    idx=((dir*16+col)*4+t)*32;mask='0;bin=c-col-1;
    shift=bin+17-(L+1+3*t);
    if(h==0 && dir==0)begin
      if(bin+17==P+1+3*t)mask=14;
      if(shift>=0 && shift<32)mask=1;
      if(bin+17==C+1+3*t)mask=48;
    end
    if(h==0 && dir==1 && col<=RETURN_GROUPS && c==RUN+RETURN_EXTRA+3+t-col)mask=32'hf000f;
    if(h==1 && dir==0 && bin==RUN+RETURN_EXTRA+8+t)mask=32'h303;
    if(valid[idx+:32]!==mask)$fatal(1,"SRF valid C%0d h%0d dir%0d col%0d tile%0d got %h expected %h",c,h,dir,col,t,valid[idx+:32],mask);
    for(int j=0;j<32;j++)if(mask[j])begin
      segment=0;
      if(h==0 && dir==0)begin
        case(j)
         0:segment={8{8'(32-shift)}};
         1,4:segment={8{8'h80}};
         2,5:segment={8{8'h3f}};
        endcase
      end else for(int l=0;l<8;l++)begin
        value=(j<2)?bf(32*(8*((t+3)%4)+l+1)):16'h0000;
        if(h==1)value=value|16'h8000;
        segment[l*8+:8]=j[0]?value[15:8]:value[7:0];
      end
      if(data[(idx+j)*64+:64]!==segment)
        $fatal(1,"SRF data C%0d h%0d dir%0d col%0d tile%0d S%0d got %h expected %h",c,h,dir,col,t,j,data[(idx+j)*64+:64],segment);
    end
  end
 end
end
// Independent timeline: these checks run on every scheduled edge, including idle edges.
integer next_push[5]='{default:0};
always @(posedge clk_i)if(!file_probe&&program_running_o)begin
 for(int k=0;k<5;k++)if(dut.gen_hemisphere[0].u_half.enqueue[3+k])begin
   if(next_push[k]>=n[7+k] || dut.gen_hemisphere[0].u_half.word_q[3+k]!==ddr[(7+k)*64+next_push[k]][127:0])
     $fatal(1,"wrong FIFO payload kind=%0d",7+k);
   next_push[k]++;
 end
end
always @(posedge clk_i)if(!file_probe&&program_running_o)begin
 int c;logic [12:0] expected_issue;
 c=int'(program_schedule_cycle_o);
 expected_issue='0;
 // The VXM queues must dispatch together and issue their decoded configuration two edges later.
 if(dut.gen_vxm_execution.u_vxm_subsystem.dispatch_valid!==((c==VXM_DISPATCH)?8'h03:0) ||
    `V.local_issue_valid_i!==((c==VXM_DISPATCH+2)?8'h03:0) || `V.global_issue_valid_i!==(c==VXM_DISPATCH+2) ||
    (c==VXM_DISPATCH+2 && (`V.local_issue_instruction_i!==56'h4 || `V.global_issue_instruction_i!==0)))
   $fatal(1,"VXM program issue at C%0d",c);
 for(int k=5;k<=11;k++)for(int i=0;i<n[k];i++)if(c==ddr[k*64+i][159:128])begin
   int q;logic [127:0] issued; q=k==5?0:k==6?1:k-4;
   expected_issue[q]=1;
   case(k)
     7:issued=`M.u_frontend.u_control.load_head;
     8:issued=`M.u_frontend.u_dequant_control.param_head;
     9:issued=`M.u_frontend.u_dequant_control.dequant_head;
    10:issued=`M.u_frontend.u_control.compute_head;
    11:issued=`M.u_backend.head;
    default:issued=dut.gen_hemisphere[0].u_half.word_q[q];
   endcase
   if(issued!==ddr[k*64+i][127:0])$fatal(1,"wrong issued command at cycle=%0d target=%0d",c,k);
   $display("issued cycle=%0d target=%0d word=%032h aux=%08h",c,k,issued,ddr[k*64+i][191:160]);
   if(k<=6 && (dut.gen_hemisphere[0].u_half.word_q[q]!==ddr[k*64+i][127:0] ||
                dut.gen_hemisphere[0].u_half.aux_q[q]!==ddr[k*64+i][191:160]))
     $fatal(1,"wrong issue payload cycle=%0d kind=%0d",c,k);
 end
 if(dut.gen_hemisphere[0].u_half.launch!==expected_issue || dut.gen_hemisphere[1].u_half.launch!==0)
   $fatal(1,"instruction mask cycle=%0d expected=%h",c,expected_issue);
 $display("cycle=%0d issue=%h mxm=%h sxm=%h srf_to_vxm=%h vxm_out=%h",c,dut.gen_hemisphere[0].u_half.launch,`H.mxm_west_valid,`H.sxm_west_valid,`H.mem_west_valid,`V.produced_valid);
 for(int t=0;t<4;t++)begin
  logic [31:0] mx, sx, sr, vx, input_mask;
  logic [127:0] d;
  mx=c==CAP+t?3:c==RUN+t?32'h000f000c:0;
  sx=c==RUN+1+t?32'h000f000f:0;
  sr=c==RUN+RETURN_EXTRA+3+t?32'h000f000f:0;
  vx=c==RUN+RETURN_EXTRA+8+t?32'h303:0;
  if(`H.mxm_west_valid[t*32+:32]!==mx || `H.sxm_west_valid[t*32+:32]!==sx ||
     `H.mem_west_valid[t*32+:32]!==sr || `V.produced_valid[(4+t)*32+:32]!==vx ||
     `V.produced_valid[t*32+:32]!==0 ||
     mem_east_edge_valid_o[(4+t)*32+:32] !== ((c==RUN+RETURN_EXTRA+25+t)?32'h303:0))
    $fatal(1,"SRF valid mismatch at %0d tile %0d",c,t);
  input_mask=0;
  if(c==P+1+3*t)input_mask=14;
  if(c>=L+1+3*t && c<L+33+3*t)input_mask=1;
  if(c==C+1+3*t)input_mask=48;
  if(`H.sxm_east_valid[t*32+:32]!==input_mask)$fatal(1,"MXM input mask %0d tile %0d",c,t);
  for(int j=0;j<32;j++)if(input_mask[j])begin
    logic [7:0] datum; datum=0;
    case(j)
     0:datum=8'(32-(c-(L+1+3*t)));
     1,4:datum=8'h80;
     2,5:datum=8'h3f;
    endcase
    if(`H.sxm_east_data[(t*32+j)*64+:64]!=={8{datum}})$fatal(1,"MXM input data at %0d",c);
  end
  for(int j=0;j<32;j++)if(sr[j] && j>=2 && `H.mem_west_data[(t*32+j)*64+:64]!==0)
    $fatal(1,"companion VXM input at %0d",c);
  if(c==CAP+t || c==RUN+1+t || c==RUN+RETURN_EXTRA+3+t || c==RUN+RETURN_EXTRA+8+t || c==RUN+RETURN_EXTRA+25+t)begin
    if(c==CAP+t)d=`H.mxm_west_data[t*2048+:128];
    else if(c==RUN+1+t)d=`H.sxm_west_data[t*2048+:128];
    else if(c==RUN+RETURN_EXTRA+3+t)d=`H.mem_west_data[t*2048+:128];
    else if(c==RUN+RETURN_EXTRA+8+t)d=`V.produced_data[(4+t)*2048+:128];
    else d=mem_east_edge_data_o[(4+t)*2048+:128];
    $display("data cycle=%0d tile=%0d S01=%016h S00=%016h",c,t,d[127:64],d[63:0]);
    if(c==RUN+RETURN_EXTRA+25+t)for(int l=0;l<8;l++)
      if({d[64+l*8+:8],d[l*8+:8]}!==(16'h8000|bf(32*(8*((t+3)%4)+l+1))))
        $fatal(1,"top output cycle=%0d tile=%0d lane=%0d",c,t,l);
  end
  if(c==CAP+t)for(int l=0;l<8;l++)if({`H.mxm_west_data[(t*32+1)*64+l*8+:8],`H.mxm_west_data[t*2048+l*8+:8]}!==bf(32*(8*t+l+1)))$fatal(1,"MXM at %0d",c);
  if(c==RUN+1+t || c==RUN+RETURN_EXTRA+3+t)for(int l=0;l<8;l++)begin
   logic [15:0] actual;
   if(c==RUN+1+t)actual={`H.sxm_west_data[(t*32+1)*64+l*8+:8],`H.sxm_west_data[t*2048+l*8+:8]};
   else actual={`H.mem_west_data[(t*32+1)*64+l*8+:8],`H.mem_west_data[t*2048+l*8+:8]};
   if(actual!==bf(32*(8*((t+3)%4)+l+1)))$fatal(1,"SXM/SRF at %0d",c);
  end
  if(`V.produced_valid[(4+t)*32])begin
   for(int l=0;l<8;l++)if({`V.produced_data[((4+t)*32+1)*64+l*8+:8],`V.produced_data[(4+t)*2048+l*8+:8]}!==(16'h8000|bf(32*(8*((t+3)%4)+l+1))))$fatal(1,"VXM data");
   results++;
  end
 end
end
always @(posedge clk_i)if(rst_ni&&!bad_vector&&(dut.first_fault.valid||dut.ctrl_fault||dut.stream_conflict_o||dut.mxm_fault_o||dut.sxm_fault_o||dut.vxm_fault_o))
 $fatal(1,"native chain fault C%0d first=%h",program_schedule_cycle_o,dut.first_fault);
always @(posedge clk_i)if(rst_ni&&fifo_test)begin
 if(|trq||(|iarv)||(|dut.consume)||(|dut.i_completed)||dut.prog_start||program_done_o)
   $display("SXM image t=%0t TCM=%h I_AR=%h take=%h CQ=%h start=%b done=%b",$time,trq,iarv,dut.consume,dut.i_completed,dut.prog_start,program_done_o);
 if($time==2001||$time==8001)
   $display("SXM state t=%0t ctrl=%b load=%b ready=%b exec=%b idle=%b drain=%b fault=%h cycle=%0d issued=%0d segments=%0d",
      $time,dut.ctrl_fault,dut.load_complete,dut.start_ready,dut.exec_ready,dut.exec_idle,dut.drained,dut.first_fault,program_schedule_cycle_o,fifo_issued,fifo_segments);
end
initial #50000 $fatal(1,"native chain timeout");
`undef M
`undef H
`undef V
endmodule
