// Construct LSB-first v1 packets, then use only physical load/PRIME/run pins.
`timescale 1ns/1ps
module sxm_macro_stream_tb #(parameter T=2);
 bit clk,rst_n,wr,prime,run,last,rotq;always #5 clk=!clk;
 logic [16:0] addr;logic [3:0] strb;logic [95:0] data;logic [31:0] cycle;
 wire [1:0] ready,idle,fault,issue,done_dec;
 wire [15:0] op[2];logic [4095:0] image;integer pos,checks=0;
 for(genvar q=0;q<2;q++)begin:g
   lpu_sxm_local_imem_frontend #(.T(T),.ROT(q),.DEPTH(32)) u(.clk,.rst_n,.program_reset_i(1'b0),
     .wr(wr && rotq==q),.prime(prime && rotq==q),.run,.last,.addr,.strb,.data,.cycle,
     .ready(ready[q]),.idle(idle[q]),.fault(fault[q]),.issue(issue[q]),.op(op[q]));
   assign done_dec[q]=u.u_macro.decoder_done_o;
 end
 task automatic put(input int width_,input logic [63:0] val);
   for(int i=0;i<width_;i++)image[pos+i]=val[i];pos+=width_;
 endtask
 task automatic reset(input bit rotate=0);
   @(negedge clk);rst_n=0;run=0;prime=0;wr=0;cycle=0;rotq=rotate;
   @(negedge clk);rst_n=1;image=0;pos=0;strb=7;
 endtask
 task automatic header(input int count,input bit en=1);
   put(32,(count<<4)|5|(int'(en)<<1));put(64,0);
 endtask
 task automatic common(input int nd,input int step_,input int start);
   put(3,nd);if(nd!=0)put(36,step_);put(32,start);
 endtask
 task automatic tpl(input int n,input bit ext,input int native,input int shape,input int target);
   put(1,n!=1);if(n!=1)put(16,n-1);
   put(1,ext);put(15,native);if(!ext)begin put(2,shape);put(2,target);end
 endtask
 task automatic load_image;
   int words;words=(pos+95)/96;
   for(int i=0;i<words;i++)begin
     wr=1;addr=3+i;data=image[i*96+:96];last=i==words-1;@(negedge clk);
   end
   wr=0;prime=1;@(negedge clk);prime=0;
 endtask
 task automatic await_ready;
   int i;i=0;
   while(!ready[rotq] && !fault[rotq] && i<160)begin @(negedge clk);i++;end
   if(!ready[rotq] || fault[rotq])$fatal(1,"PRIME timeout/fault case %0d",checks);
 endtask
 task automatic rejected(input string why);
   int i;i=0;while(!fault[rotq] && i<160)begin @(negedge clk);i++;end
   if(!fault[rotq] || issue!=0 || ready[rotq])$fatal(1,"missing reject: %s",why);
   $display("CHECK reject %s",why);checks++;
 endtask
 localparam NATIVE=(40<<6)|4|(1<<12);
 initial begin
   if($test$plusargs("CMODEL"))begin
     logic [95:0] words[0:3];$readmemh("reference.hex",words);
     for(int q=0;q<2;q++)begin
       reset(1'(q));image[191:0]={words[2*q+1],words[2*q]};pos=192;
       load_image();await_ready();
       for(int c=0;c<=40;c++)begin
         bit fire;logic [15:0] operand;
         fire=c==20 || c==20+(q?1:8) || c==20+2*(q?1:8);
         operand=q?16'(((T-1)<<13)|(1<<12)|(8<<6)|4):16'('h8000|(1<<12)|(6<<6)|2);
         cycle=c;run=1;#1;
         if(fault!==0 || issue[q]!==fire || (fire && op[q]!==operand))
           $fatal(1,"CModel image T%0d q%0d cycle%0d got %h",T,q,c,op[q]);
         @(negedge clk);
       end
       if(idle[q]!==1)$fatal(1,"CModel image failed to drain");
     end
     $display("PASS 93feea4 CModel T/P fixtures T=%0d, six absolute issues and operands",T);$finish;
   end
   reset();header(12);common(1,1,2);tpl(12,0,NATIVE,0,0);
   for(int i=1;i<12;i++)put(1,0);
   load_image();await_ready();
   if(done_dec[0])$fatal(1,"long PRIME waited for tail instead of bounded prefix");
   for(int c=0;c<18;c++)begin
     run=1;cycle=c;#1;
     if(fault!=0 || issue[0]!==((c>=2)&&(c<14)) ||
        (issue[0] && op[0]!==16'(NATIVE|16'h8000)))$fatal(1,"dense issue cycle %0d",c);
     @(negedge clk);
   end
   if(!idle[0] || !done_dec[0])$fatal(1,"long stream did not drain");checks++;
   reset(1);header(2);common(0,0,5);tpl(2,1,NATIVE|(1<<13),0,0);
   put(32,2);put(32,2);put(32,0);put(32,2);put(32,5);put(32,0);put(2,0);
   put(5,31);put(1,1);put(32,11);put(32,0);load_image();await_ready();
   for(int c=0;c<28;c++)begin bit expected;
     expected=c==5||c==7||c==10||c==12||c==16||c==18||c==21||c==23;
     run=1;cycle=c;#1;
     if(fault!=0 || issue[1]!==expected || (expected && op[1]!==16'(NATIVE|(1<<13))))$fatal(1,"extended cycle %0d",c);
     @(negedge clk);
   end
   if(!idle[1])$fatal(1,"extended not retired");checks++;
   for(int j=0;j<2;j++)begin
     reset();header(j==0?11:0,j!=0);put(48,'1);put(64,'1);load_image();await_ready();
     if(!idle[0] || !done_dec[0] || issue!=0)$fatal(1,"skip to last");checks++;
   end
   // Shape 2: outer step is residual+1. Shape 3: it also includes the inner span.
   for(int shape=2;shape<=3;shape++)begin
     reset();header(1);common(0,0,8);tpl(1,0,NATIVE,shape,0);
     if(shape==3)begin put(11,1);put(8,1);put(10,0);end
     put(9,1);put(15,2);put(12,0);load_image();await_ready();
     for(int c=0;c<17;c++)begin bit want;
       want=c==8 || (shape==2 && c==11) || (shape==3 && (c==10 || c==13 || c==15));
       run=1;cycle=c;#1;
       if(issue[0]!==want || fault!==0)$fatal(1,"compact shape%0d C%0d",shape,c);
       @(negedge clk);
     end
     if(idle[0]!==1)$fatal(1,"compact not retired");checks++;
   end
   reset();header(1);image[28]=1;load_image();rejected("reserved header bit 28");
   reset();header(1);common(0,0,1);tpl(1,0,NATIVE,0,1);load_image();rejected("compact target");
   reset();header(1);common(0,0,1);tpl(1,0,NATIVE|(1<<13),0,0);load_image();rejected("T shift nonzero");
   reset(1);header(1);common(0,0,1);tpl(1,0,NATIVE|(2<<13),0,0);load_image();rejected("P shift equals T");
   reset();header(1);common(0,0,1);tpl(1,0,NATIVE|31,0,0);load_image();rejected("pair crosses stream boundary");
   reset();header(2);common(1,3,4);tpl(2,0,NATIVE,1,0);put(11,1);put(8,2);put(10,0);put(1,0);
   load_image();rejected("second base equals previous end");
   reset();header(1);common(0,0,2);tpl(1,0,NATIVE,0,0);load_image();await_ready();
   cycle=3;run=1;@(negedge clk);rejected("late issue");
   reset();header(1);common(0,0,2);tpl(1,0,NATIVE,0,0);put(1,1);load_image();rejected("tail padding");
   reset();header(1);common(0,0,2);tpl(1,0,NATIVE,0,0);pos=((pos+95)/96+1)*96;
   load_image();rejected("trailing zero word");
   reset();header(1);common(0,0,2);tpl(1,1,NATIVE,0,0);load_image();rejected("truncated extended");
   reset();header(1);common(0,0,32'hffffffff);tpl(1,0,NATIVE,1,0);put(29,1);load_image();rejected("end overflows 32 bits");
   if(checks!=17)$fatal(1,"directed coverage incomplete: %0d",checks);
   $display("PASS SXM bounded prefix, schedule, errors and retirement: %0d checks",checks);$finish;
 end
 initial begin #100000;$fatal(1,"watchdog");end
endmodule
