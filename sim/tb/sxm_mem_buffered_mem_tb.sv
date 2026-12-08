`timescale 1ns/1ps
// Actual single-port SRAM leaves, diagonal commands and SR-facing SXM ports.
// Root commands are statically scheduled, never delayed based on DUT ready.
module sxm_mem_buffered_mem_tb #(parameter T=4,localparam B=$clog2(T), N=8*T);
 logic clk=0,rst_n=0,run=0,trans=0,rotate=0;
 always #5 clk=~clk;
 logic [B-1:0] shift;
 logic [T*32-1:0] ev=0,wv=0;logic [T*2048-1:0] ed=0,wd=0;
 wire [T*32-1:0] eo,wo;wire [T*2048-1:0] de,dw;wire busy,fault,conflict;
 lpu_sxm_fifo_execution #(.T(T)) dut(.clk,.rst_n,.run,.trans,.local_mode(1'b1),
   .ts(6'd4),.td(6'd40),.tp(1'b1),.rotate,.rs(6'd20),.rd(6'd24),.rp(1'b1),.shift,
   .ev,.wv,.ed,.wd,.eo,.wo,.de,.dw,.busy,.fault,.conflict);
 logic sv=0,dv=0;logic [31:0] sc,dc;
 wire [T-1:0] srvalid[2],drvalid[2],sf[2],df[2];
 wire [T*64-1:0] srdata[2],drdata[2];
 for(genvar p=0;p<2;p++)begin:g_mem
   wire [T*64-1:0] sin,din;wire [T-1:0] siv,div;
   for(genvar s=0;s<T;s++)begin
     assign sin[s*64+:64]=dw[(s*32+8+p)*64+:64];
     assign din[s*64+:64]=de[(s*32+24+p)*64+:64];
     assign siv[s]=wo[s*32+8+p];assign div[s]=eo[s*32+24+p];
   end
   mem_logical_bank_column #(.P_TILE_ROWS(T),.P_MEM_BANK_DEPTH_ROWS(128)) source_mem(
     .clk_i(clk),.rst_ni(rst_n),.south_cmd_valid_i(sv),.south_cmd_i(sc),
     .stream_valid_i(siv),.stream_data_i(sin),.read_valid_o(srvalid[p]),.read_data_o(srdata[p]),.fault_valid_o(sf[p]));
   mem_logical_bank_column #(.P_TILE_ROWS(T),.P_MEM_BANK_DEPTH_ROWS(128)) dest_mem(
     .clk_i(clk),.rst_ni(rst_n),.south_cmd_valid_i(dv),.south_cmd_i(dc),
     .stream_valid_i(div),.stream_data_i(din),.read_valid_o(drvalid[p]),.read_data_o(drdata[p]),.fault_valid_o(df[p]));
 end
 function automatic [15:0] value(int r,c);return 16'(16'h1234+r*263+c*37);endfunction
 localparam START=4, READ=START+N+T+20, CHECK=READ+N+2*T+12;
 integer writes=0,reads=0;
 initial begin
   shift=0;sc=0;dc=0;
   repeat(2)@(negedge clk);rst_n=1;run=1;
   for(int c=0;c<CHECK+N+T+4;c++)begin
     int i,h,q;
     trans=c>=START && c<START+N && (c-START)%8==0;
     rotate=c>=READ+1 && c<READ+1+N;
     i=c-READ-1;h=i/8;shift=B'((T-h)%T);
     ev=0;wv=0;ed=0;wd=0;sv=0;dv=0;sc=0;dc=0;
     for(int s=0;s<T;s++)begin
       int r;r=c-START-s;
       if(r>=0 && r<N)for(int p=0;p<2;p++)begin
         ev[s*32+4+p]=1;
         for(int l=0;l<8;l++)ed[(s*32+4+p)*64+l*8+:8]=8'(value(r,s*8+l)>>(8*p));
       end
       for(int p=0;p<2;p++)begin
         ev[s*32+20+p]=srvalid[p][s];ed[(s*32+20+p)*64+:64]=srdata[p][s*64+:64];
       end
     end
     i=c-START-8;
     if(i>=0 && i<N)begin sv=1;sc=32'(((i%8)*T+i/8)<<15)|1;end
     i=c-READ;
     if(i>=0 && i<N)begin h=i/8;q=i%8;sv=1;sc=32'((q*T+(T-h)%T)<<15)|5;end
     i=c-READ-1-T;
     if(i>=0 && i<N)begin h=i/8;q=i%8;dv=1;dc=32'((q*T+h)<<15)|6;end
     i=c-CHECK;
     if(i>=0 && i<N)begin dv=1;dc=32'(i<<15);end
     @(posedge clk);#1;
     if(fault||conflict||sf[0]||sf[1]||df[0]||df[1])$fatal(1,"chain fault c=%0d",c);
     for(int s=0;s<T;s++)begin
       int row_;row_=c-CHECK-s;
       for(int p=0;p<2;p++)begin
         if(drvalid[p][s] !== (row_>=0 && row_<N))$fatal(1,"readback valid c=%0d SL%0d",c,s);
         if(row_>=0 && row_<N)begin
           for(int l=0;l<8;l++)if(drdata[p][s*64+l*8+:8] !== 8'(value(s*8+l,(row_%T)*8+row_/T)>>(8*p)))
             $fatal(1,"matrix transpose c%0d SL%0d row%0d lane%0d plane%0d",c,s,row_,l,p);
           reads++;
         end
       end
     end
     @(negedge clk);
   end
   if(busy || reads!=2*N*T)$fatal(1,"chain did not drain");
   $display("PASS T=%0d LocalTranspose -> SRAM -> DiagonalRead -> barrel rotate -> DiagonalWrite -> ordinary Read: %0d bytes",T,reads*8);
   $finish;
 end
endmodule
