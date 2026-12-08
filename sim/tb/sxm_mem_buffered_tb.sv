`timescale 1ns/1ps
// External-coordinate oracle: never reads the DUT storage or routing stages.
module sxm_mem_buffered_tb #(parameter T=4,localparam B=$clog2(T));
 logic clk=0,rst_n=0,run=0,trans=0,local_mode=1,rotate=0;
 always #5 clk=~clk;
 logic [5:0] ts,td,rs,rd;logic tp,rp;logic [B-1:0] shift;
 logic [T*32-1:0] ev,wv;logic [T*2048-1:0] ed,wd;
 wire [T*32-1:0] eo,wo;wire [T*2048-1:0] de,dw;
 wire busy,fault,conflict;
 lpu_sxm_fifo_execution #(.T(T)) dut(.*);
 localparam JOBS=12,ROTJOBS=6*T;
 integer start[JOBS],c,nt,nr;
 function automatic [7:0] tv(int j,s,r,l,p);
   return 8'(j*71+s*37+r*13+l*5+p*113);
 endfunction
 function automatic [7:0] pv(int j,s,l,p);
   return 8'(j*29+s*41+l*17+p*97);
 endfunction
 function automatic int tsource(int j);return (j%2?32:0)+4+2*(j%2);endfunction
 function automatic int tdest(int j);return (j%2?0:32)+8+2*(j%2);endfunction
 function automatic int rsource(int j);return (j%2?0:32)+20;endfunction
 function automatic int rdest(int j);return (j%2?32:0)+24;endfunction
 task automatic clear_inputs;
   trans=0;rotate=0;ev=0;wv=0;ed=0;wd=0;
 endtask
 task automatic reset_dut;
   @(negedge clk);rst_n=0;run=0;clear_inputs();
   repeat(2)@(negedge clk);rst_n=1;
 endtask
 task automatic input_byte(int s,id,l,input logic [7:0] x);
   if(id<32)begin ev[s*32+id]=1;ed[s*2048+id*64+l*8+:8]=x;end
   else begin wv[s*32+id-32]=1;wd[s*2048+(id-32)*64+l*8+:8]=x;end
 endtask
 task automatic check_cycle(int now_);
   logic [T*32-1:0] ge,gw;
   logic [T*2048-1:0] gde,gdw;
   int id,r,source_;
   ge=0;gw=0;gde=0;gdw=0;
   for(int j=0;j<JOBS;j++)for(int s=0;s<T;s++)begin
     r=now_-start[j]-s-8;
     if(r>=0 && r<8)for(int p=0;p<(j%3==0?1:2);p++)begin
       id=tdest(j)+p;
       if(id<32)begin
         ge[s*32+id]=1;
         for(int l=0;l<8;l++)gde[s*2048+id*64+l*8+:8]=tv(j,s,l,r,p);
       end else begin
         gw[s*32+id-32]=1;
         for(int l=0;l<8;l++)gdw[s*2048+(id-32)*64+l*8+:8]=tv(j,s,l,r,p);
       end
       nt++;
     end
   end
   for(int j=0;j<ROTJOBS;j++)for(int s=0;s<T;s++)if(now_==5+j+T+s)begin
     source_=(s+T-(j%T))%T;
     for(int p=0;p<(j%3==0?1:2);p++)begin
       id=rdest(j)+p;
       if(id<32)begin
         ge[s*32+id]=1;
         for(int l=0;l<8;l++)gde[s*2048+id*64+l*8+:8]=pv(j,source_,l,p);
       end else begin
         gw[s*32+id-32]=1;
         for(int l=0;l<8;l++)gdw[s*2048+(id-32)*64+l*8+:8]=pv(j,source_,l,p);
       end
       nr++;
     end
   end
   if(eo!==ge || wo!==gw)$fatal(1,"valid/leak c=%0d T=%0d",now_,T);
   for(int s=0;s<T;s++)for(int i=0;i<32;i++)begin
     if(ge[s*32+i] && de[s*2048+i*64+:64]!==gde[s*2048+i*64+:64])
       $fatal(1,"transpose/rotate East data c=%0d SL=%0d SR=%0d",now_,s,i);
     if(gw[s*32+i] && dw[s*2048+i*64+:64]!==gdw[s*2048+i*64+:64])
       $fatal(1,"transpose/rotate West data c=%0d SL=%0d SR=%0d",now_,s,i);
   end
 endtask
 initial begin
   ts=0;td=0;rs=0;rd=0;tp=0;rp=0;shift=0;nt=0;nr=0;
   start[0]=4;for(int j=1;j<JOBS;j++)start[j]=start[j-1]+8+(j%4==0?11:j%4==2?1:0);
   reset_dut();
   for(c=0;c<start[JOBS-1]+20+T;c++)begin
     run=1;clear_inputs();
     for(int j=0;j<JOBS;j++)begin
       if(c==start[j])begin trans=1;ts=6'(tsource(j));td=6'(tdest(j));tp=j%3!=0;end
       for(int s=0;s<T;s++)begin
         int r;r=c-start[j]-s;
         if(r>=0 && r<8)for(int p=0;p<(j%3==0?1:2);p++)for(int l=0;l<8;l++)
           input_byte(s,tsource(j)+p,l,tv(j,s,r,l,p));
       end
     end
     for(int j=0;j<ROTJOBS;j++)begin
       if(c==5+j)begin rotate=1;rs=6'(rsource(j));rd=6'(rdest(j));rp=j%3!=0;shift=B'(j%T);end
       for(int s=0;s<T;s++)if(c==5+j+s)
         for(int p=0;p<(j%3==0?1:2);p++)for(int l=0;l<8;l++)input_byte(s,rsource(j)+p,l,pv(j,s,l,p));
     end
     #1;check_cycle(c);
     @(posedge clk);#1;if(fault||conflict)$fatal(1,"unexpected fault c=%0d",c);
     @(negedge clk);
     // Freeze all functional pipelines with work in flight; resume same inputs.
     if(c==10)begin run=0;repeat(3)@(negedge clk);end
   end
   if(busy)$fatal(1,"failed to drain");
   $display("PASS single-array T=%0d transpose_segments=%0d rotate_segments=%0d gaps/planes/directions/all shifts/stall",T,nt,nr);
   // Reset in-flight storage/control, then the same external stream test above
   // already covered cold storage with no payload initialization.
   reset_dut();run=1;trans=1;tp=0;ts=4;td=40;
   for(int s=0;s<T;s++)input_byte(s,4,0,8'h5a);
   @(negedge clk);rst_n=0;clear_inputs();@(negedge clk);rst_n=1;
   repeat(24+T)begin @(negedge clk);if(eo||wo||busy||fault||conflict)$fatal(1,"reset leaked transaction");end
   reset_dut();run=1;trans=1;local_mode=0;
   @(negedge clk);if(!fault||busy)$fatal(1,"retired full mode accepted");
   reset_dut();run=1;trans=1;local_mode=1;tp=1;ts=31;td=40;
   @(negedge clk);if(!fault||busy)$fatal(1,"plane boundary accepted");
   reset_dut();run=1;trans=1;tp=0;ts=4;td=40;
   @(negedge clk);if(!fault)$fatal(1,"missing input accepted");
   reset_dut();run=1;trans=1;rotate=1;tp=0;rp=0;ts=4;rs=4;td=40;rd=24;
   for(int l=0;l<8;l++)input_byte(0,4,l,8'(l));
   @(negedge clk);if(!fault)$fatal(1,"duplicate input accepted");
   // Too-early T must fault without accepting a second block.
   reset_dut();run=1;trans=1;rotate=0;tp=0;ts=4;td=40;
   for(int s=0;s<T;s++)for(int l=0;l<8;l++)input_byte(s,4,l,8'(l));
   @(negedge clk);if(fault)$fatal(1,"legal T fault");
   @(negedge clk);if(!fault)$fatal(1,"short T interval accepted");
   // Active output and passive producer on the same destination must collide.
   reset_dut();run=1;trans=0;rotate=0;rs=52;rd=24;rp=0;shift=0;
   for(int c=0;c<2*T+4;c++)begin
     clear_inputs();rotate=c==0;
     for(int s=0;s<T;s++)if(c==s)for(int l=0;l<8;l++)input_byte(s,52,l,8'(s*13+l));
     if(c==T-1)for(int l=0;l<8;l++)input_byte(0,24,l,8'he7);
     @(negedge clk);
   end
   if(!conflict || fault)$fatal(1,"output collision not reported");
   $display("PASS reset and negative contracts T=%0d",T);$finish;
 end
endmodule
