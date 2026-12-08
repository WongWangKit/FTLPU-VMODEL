// Fixed-latency SR pipeline. Bubbles shift like data. Only valid bits reset.
module lpu_sxm_delay #(parameter W=1,D=1)(
  input wire clk,rst_n,ce,v, input wire [W-1:0] x, output wire vo,output wire [W-1:0] y);
  if(D==0) begin assign vo=v; assign y=x; end else begin
    logic [D-1:0] valid;
    logic [W-1:0] data[D];
    always_ff @(posedge clk or negedge rst_n)
      if(!rst_n) valid<='0; else if(ce) valid<=(valid<<1)|D'(v);
    always_ff @(posedge clk) if(ce)begin
      if(v)data[0]<=x;
      for(int j=1;j<D;j++)if(valid[j-1])data[j]<=data[j-1];
    end
    assign vo=valid[D-1]; assign y=data[D-1];
  end
endmodule

// MEM-buffered SXM: one 8x8x16-bit array per SL and a cyclic barrel switch.
// Full-matrix block exchange belongs to MEM diagonal Read/Write scheduling.
// local_mode=0 is a retired instruction and is rejected without side effects.
module lpu_sxm_fifo_execution #(parameter T=4, localparam B=$clog2(T))(
 input wire clk,rst_n,run,trans,local_mode,rotate,
 input wire [5:0] ts,td,rs,rd,input wire tp,rp,input wire [B-1:0] shift,
 input wire [T*32-1:0] ev,wv,input wire [T*2048-1:0] ed,wd,
 output wire [T*32-1:0] eo,wo,output wire [T*2048-1:0] de,dw,
 output wire busy,output logic fault,conflict);
 localparam P=4;
 wire [T*P*6-1:0] sel,dsel;
 wire [T*P-1:0] rv,take,put;
 wire [T*P*64-1:0] data,wdata;
 wire [T-1:0] bad;
 wire clash;
 integer local_left,rot_left,cool;
 wire tx=run && trans && local_mode && !cool &&
     (!tp || (ts[4:0]!=31 && td[4:0]!=31));
 wire rx=run && rotate && (!rp || (rs[4:0]!=31 && rd[4:0]!=31));
 assign busy=(local_left!=0 || rot_left!=0);
 always_ff @(posedge clk or negedge rst_n)begin
   if(!rst_n)begin local_left<=0;rot_left<=0;cool<=0;fault<=0;conflict<=0;end
   else if(run)begin
     if(local_left)local_left<=local_left-1;
     if(rot_left)rot_left<=rot_left-1;
     if(cool)cool<=cool-1;
     if(tx)begin cool<=7;local_left<=16+T-2;end
     if(rx)rot_left<=2*T-1;
     fault<=fault || (trans && !tx) || (rotate && !rx) || (|bad);
     conflict<=conflict || clash;
   end
 end
 lpu_sxm_stream_boundary #(.T(T),.PORTS(P)) boundary(
   .clk_i(clk),.rst_ni(rst_n),.run_i(run),.east_valid_i(ev),.west_valid_i(wv),
   .east_data_i(ed),.west_data_i(wd),.east_valid_o(eo),.west_valid_o(wo),
   .east_data_o(de),.west_data_o(dw),.read_sel_i(sel),.read_valid_o(rv),.read_data_o(data),
   .consume_i(take),.write_sel_i(dsel),.write_valid_i(put),.write_data_i(wdata),.conflict_o(clash));
 logic next_columns;
 always_ff @(posedge clk or negedge rst_n)
   if(!rst_n)next_columns<=0;else if(tx)next_columns<=!next_columns;

 // Same-vector segments align at t+T-1; the combinational barrel has B
 // stages and exactly ONE register at its output. All lanes share selects.
 wire [127:0] route[B+1][T];
 wire [T-1:0] route_valid[B+1];
 wire rcmd;wire [B+6:0] rout;
 lpu_sxm_delay #(.W(B+7),.D(T-1)) rc(clk,rst_n,run,rx,{shift,rp,rd},rcmd,rout);
 for(genvar g=0;g<B;g++)begin:g_barrel
   for(genvar d=0;d<T;d++)begin:g_dest
     localparam SRC=(d+T-(1<<g))%T;
     assign route[g+1][d]=rout[7+g]?route[g][SRC]:route[g][d];
     assign route_valid[g+1][d]=rout[7+g]?route_valid[g][SRC]:route_valid[g][d];
   end
 end
 for(genvar s=0;s<T;s++)begin:g_sl
   wire trig,columns,planes;wire [5:0] src,dst;
   lpu_sxm_delay #(.W(14),.D(s)) tc(clk,rst_n,run,tx,{next_columns,tp,ts,td},
     trig,{columns,planes,src,dst});
   logic [2:0] index;logic active,cq,pq;logic [5:0] sq,dq;
   wire valid=trig||active, p=trig?planes:pq, orient=trig?columns:cq;
   wire [2:0] row=trig?3'd0:index;
   wire [5:0] source=trig?src:sq, dest=trig?dst:dq;
   always_ff @(posedge clk or negedge rst_n)
     if(!rst_n)begin active<=0;index<=0;end else if(run && valid)begin
       active<=row!=7;index<=row+1'b1;
       if(trig)begin cq<=columns;pq<=planes;sq<=src;dq<=dst;end
     end
   // One array, 64 element registers. Read old row/column before the edge;
   // NBA writes replace only the row/column already consumed at that edge.
   // Alternate orientation even across gaps. No payload reset or block FIFO.
   logic [15:0] cells[8][8];
   wire missing=valid && (!rv[P*s] || (p&&!rv[P*s+1]));
   for(genvar r=0;r<8;r++)for(genvar l=0;l<8;l++)begin:g_cell
     wire selected=orient ? row==l : row==r;
     localparam integer LROW=r, LCOL=l;
     wire [15:0] incoming=orient ?
       {p?data[(P*s+1)*64+LROW*8+:8]:8'b0,data[P*s*64+LROW*8+:8]} :
       {p?data[(P*s+1)*64+LCOL*8+:8]:8'b0,data[P*s*64+LCOL*8+:8]};
     always_ff @(posedge clk)if(run && valid && !missing && selected)cells[r][l]<=incoming;
   end
   wire out,pout,cout;wire [5:0] dest_o;wire [2:0] col;
   lpu_sxm_delay #(.D(8),.W(11)) tc_out(clk,rst_n,run,valid&&!missing,
     {orient,p,dest,row},out,{cout,pout,dest_o,col});
   wire [127:0] result;
   for(genvar j=0;j<8;j++)for(genvar a=0;a<2;a++)
     assign result[64*a+8*j+:8]=cout ? cells[col][j][8*a+:8] : cells[j][col][8*a+:8];

   wire rot_in,pr;wire [5:0] sr;
   lpu_sxm_delay #(.D(s),.W(7)) rr(clk,rst_n,run,rx,{rp,rs},rot_in,{pr,sr});
   wire rm=rot_in && (!rv[P*s+2] || (pr&&!rv[P*s+3]));
   lpu_sxm_delay #(.D(T-1-s),.W(128)) align_rot(clk,rst_n,run,rot_in&&!rm,
     {pr?data[(P*s+3)*64+:64]:64'b0,data[(P*s+2)*64+:64]},route_valid[0][s],route[0][s]);
   wire switched;wire [134:0] packet;
   lpu_sxm_delay #(.D(1),.W(135)) exchange(clk,rst_n,run,rcmd && route_valid[B][s],
     {rout[6:0],route[B][s]},switched,packet);
   wire rot_out,rot_pair;wire [5:0] rot_dst;wire [127:0] rot_data;
   lpu_sxm_delay #(.D(s),.W(135)) dest_rot(clk,rst_n,run,switched,
     packet,rot_out,{rot_pair,rot_dst,rot_data});
   for(genvar a=0;a<2;a++)begin
     localparam K=P*s+a;
     assign sel[K*6+:6]=(source+6'(a))^6'h20;
     assign sel[(K+2)*6+:6]=(sr+6'(a))^6'h20;
     assign take[K]=valid&&!missing&&(a==0||p);
     assign take[K+2]=rot_in&&!rm&&(a==0||pr);
     assign put[K]=out&&(a==0||pout);
     assign put[K+2]=rot_out&&(a==0||rot_pair);
     assign dsel[K*6+:6]=(dest_o+6'(a))^6'h20;
     assign dsel[(K+2)*6+:6]=(rot_dst+6'(a))^6'h20;
     assign wdata[K*64+:64]=result[a*64+:64];
     assign wdata[(K+2)*64+:64]=rot_data[a*64+:64];
   end
   assign bad[s]=missing||rm||
     (valid&&rot_in&&(source==sr || (p&&source+6'd1==sr) || (pr&&sr+6'd1==source)));
 end
`ifndef SYNTHESIS
 initial if(T!=2 && T!=4 && T!=8)$fatal(1,"SXM supports T=2/4/8");
`endif
endmodule
