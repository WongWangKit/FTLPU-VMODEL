`timescale 1ns/1ps
module mem_diag_contract_tb #(parameter T=4);
 logic clk=0,rst_n=0,v=0;logic [31:0] cmd;logic [T*64-1:0] din;
 always #5 clk=!clk;
 wire [T-1:0] rv,consume,err,dir;wire [T*64-1:0] dout;wire [T*5-1:0] sid;
 mem_logical_bank_column #(.P_TILE_ROWS(T),.P_MEM_BANK_DEPTH_ROWS(32)) dut(.clk_i(clk),.rst_ni(rst_n),
   .south_cmd_valid_i(v),.south_cmd_i(cmd),.stream_valid_i({T{1'b1}}),.stream_data_i(din),
   .stream_consume_o(consume),.read_valid_o(rv),.read_data_o(dout),.read_stream_dir_o(dir),
   .read_stream_idx_o(sid),.fault_valid_o(err));
 logic [63:0] gold[T][32];
 task automatic access(int op,root_,tag,hop);
   bit wr;wr=op==1||op==6;
   cmd=(root_<<15)|(hop==3?32'h40000000:0)|9'h168|op;v=1;
   for(int s=0;s<T;s++)din[64*s+:64]=64'(tag*12345+s);
   for(int c=0;c<=hop*(T-1);c++)begin
     @(posedge clk);#1;
     for(int s=0;s<T;s++)begin
       int physical;physical=(op==5||op==6)?(root_/T*T+(root_+s)%T):root_;
       if(err[s]||rv[s]!==(!wr && c==hop*s)||consume[s]!==(wr && c==hop*s))$fatal(1,"MEM edge");
       if(c==hop*s)begin
         if(wr)gold[s][physical]=din[64*s+:64];
         else if(dout[64*s+:64]!==gold[s][physical]||sid[5*s+:5]!=13||dir[s]!=1)
           $fatal(1,"MEM op%0d tile%0d root%0d row%0d",op,s,root_,physical);
       end
     end
     @(negedge clk);v=0;
   end
 endtask
 initial begin repeat(2)@(negedge clk);rst_n=1;
   for(int n=0;n<32;n++)access(1,n,1+n,1);
   for(int n=0;n<32;n++)access(5,n,0,1);
   for(int n=0;n<T;n++)access(6,32-T+n,50+n,3);
   for(int n=0;n<32;n++)access(0,n,0,1);
   $display("PASS MEM registered diagonal read/write, wrapped last group and untouched rows T=%0d",T);$finish;
 end
endmodule
