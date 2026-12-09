`timescale 1ns/1ps
module sxm_fifo_contract_tb #(parameter T=4,localparam W=8*T, B=$clog2(T), SB=B<2?2:B);
 logic clk=0,rst_n=0,run=0,wr=0,prime=0,last=0,rot=0;
 always #5 clk=!clk;
 logic [16:0] addr;logic [95:0] data;logic [31:0] cycle;
 wire issue,ready,idle,ff;wire [15:0] op;
 logic rw=0,rprime=0,execute_rot_image=0;
 wire ri,rr,ri_idle,rf;wire [15:0] ro;
 lpu_sxm_local_imem_frontend #(.T(T),.ROT(1),.DEPTH(8)) rotate_front(
   .clk,.rst_n,.program_reset_i(1'b0),.wr(rw),.prime(rprime),.last,.addr,.strb(4'h7),.data,.run,.cycle,
   .issue(ri),.ready(rr),.idle(ri_idle),.op(ro),.fault(rf));
 lpu_sxm_local_imem_frontend #(.T(T),.DEPTH(8)) front(.clk,.rst_n,.program_reset_i(1'b0),.wr,.prime,.last,.addr,.strb(4'h7),
   .data,.run,.cycle,.issue,.ready,.idle,.op,.fault(ff));
 logic [T*32-1:0] ev,wv;logic [T*2048-1:0] ed,wd;wire [T*32-1:0] eo,wo;
 wire [T*2048-1:0] de,dw;wire busy,fail,clash;
 lpu_sxm_fifo_execution #(.T(T)) dut(.clk,.rst_n,.run,.trans(issue),.local_mode(op[15]),
   .ts(op[5:0]),.td(op[11:6]),.tp(op[12]),.rotate(execute_rot_image?ri:rot),
   .rs(execute_rot_image?ro[5:0]:6'd34),.rd(execute_rot_image?ro[11:6]:6'd14),.rp(execute_rot_image?ro[12]:1'b1),
   .shift(execute_rot_image?ro[13+:$clog2(T)]:$clog2(T)'(1)),.ev,.wv,.ed,.wd,.eo,.wo,.de,.dw,.busy,.fault(fail),.conflict(clash));
 function automatic byte value(int m,row,col,p);
   return 8'(m*89+row*29+col*7+p*103);
 endfunction
 task automatic reset_dut;
   @(negedge clk);rst_n=0;run=0;wr=0;prime=0;rot=0;ev=0;wv=0;cycle=0;
   @(negedge clk);rst_n=1;
 endtask
 task automatic image_load(bit loc,int selector);
   logic [95:0] payload;
   // No dictionary, issue at 2, one compact 1D descriptor, count=2.
   int z;payload='0;payload[3+:32]=2;payload[37+:6]=4;payload[43+:6]=40;payload[49]=1;
   payload[50+SB+:2]=1;z=54+SB;
   if(!loc)begin
     // Preserve the actual retired full-transpose selector bytes as negative
     // fixtures; do not translate them to a different invalid v1 operation.
     payload='0;payload[3+:32]=2;payload[37+:2]=1;
     payload[39+:6]=4;payload[45+:6]=40;payload[51+:4]=4'(selector);z=55;
   end
   payload[z+:11]=1;payload[z+11+:8]=loc?7:W-1;
   wr=1;addr=6;last=0;data=96'h17;@(negedge clk);
   addr=7;last=1;data=payload;@(negedge clk);wr=0;prime=1;
   @(negedge clk);prime=0;repeat(32)@(negedge clk);
 endtask
 task automatic check_mode(bit loc);
   int width_,nr,nt,first;
   reset_dut();image_load(loc,13);if(!ready||ff)$fatal(1,"Macro96 PRIME");
   execute_rot_image=loc;
   if(loc)begin
     rw=1;addr=0;last=0;data=96'h17;@(negedge clk);
     addr=1;last=1;data=0;data[3+:32]=2;data[50+SB+:2]=1;data[37+:12]={6'd14,6'd34};data[49]=1;data[50+:B]=B'(T-1);
     data[54+SB+:11]=2;@(negedge clk);rw=0;rprime=1;@(negedge clk);rprime=0;repeat(32)@(negedge clk);
     if(!rr||rf)$fatal(1,"rotate macro PRIME");
   end
   width_=loc?8:W;nr=0;nt=0;first=-1;
   for(int c=0;c<3*width_+T+4;c++)begin
     cycle=c;run=1;ev=0;wv=0;ed=0;wd=0;
     // Concurrent rotate jobs on distinct W inputs, three consecutive issues.
     rot=loc && c>=2 && c<5;
     for(int s=0;s<T;s++)begin
       int a,m,row;a=c-2-s;m=a/width_;row=a%width_;
       if(a>=0 && m<2)for(int p=0;p<2;p++)begin
         ev[32*s+4+p]=1;
         for(int l=0;l<8;l++)ed[2048*s+64*(4+p)+8*l+:8]=value(m,row,8*s+l,p);
       end
       if(loc && a>=0 && a<3)for(int p=0;p<2;p++)begin
         wv[32*s+2+p]=1;wd[2048*s+64*(2+p)+:64]=64'(321+a*94+s*13+p);
       end
     end
     #1;
     for(int s=0;s<T;s++)begin
       int a,m,row,j,o;a=c-2-width_-s;m=a/width_;row=a%width_;j=c-2-T-s;o=(s+1)%T;
       for(int p=0;p<2;p++)begin
         if(wo[s*32+8+p] !== (a>=0 && m<2))$fatal(1,"transpose valid c%0d sl%0d",c,s);
         if(a>=0 && m<2)begin
           if(first<0)first=c;
           for(int l=0;l<8;l++)if(dw[2048*s+64*(8+p)+8*l+:8]!==value(m,loc?l:8*s+l,loc?8*s+row:row,p))
             $fatal(1,"transpose data c%0d sl%0d lane%0d",c,s,l);
           nt++;
         end
         if(eo[s*32+14+p] !== (loc && j>=0 && j<3))$fatal(1,"rotate valid");
         if(loc && j>=0 && j<3)begin
           if(de[2048*s+64*(14+p)+:64]!==64'(321+j*94+o*13+p))$fatal(1,"rotate data");nr++;
         end
       end
       if(eo[32*s+:32] & ~32'hc000 || wo[32*s+:32] & ~32'h300)$fatal(1,"leaked consumed stream");
     end
     @(negedge clk);
   end
   if(fail||clash||ff||rf||busy||!idle||!ri_idle||nt!=4*T*width_||nr!=(loc?6*T:0))$fatal(1,"counts/drain");
   $display("SXM T=%0d local=%0d first_offset=%0d checked_segments=%0d rotate=%0d",T,loc,first-2,nt,nr);
 endtask
 initial begin check_mode(1);
   reset_dut();image_load(0,13);if(!ff||ready)$fatal(1,"retired full transpose accepted");
   reset_dut();image_load(0,14);if(!ff||ready)$fatal(1,"retired selector accepted");
   reset_dut();image_load(1,13);run=1;cycle=2;ev=0;@(negedge clk);
   if(!fail)$fatal(1,"missing scheduled beat did not fault");
   $display("PASS SXM FIFO Macro96 wave and negative contracts");$finish;
 end
endmodule
