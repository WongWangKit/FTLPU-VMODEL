// Adapt vector AXI bursts (16 or 32 bytes) to aligned 32-byte external
// beats. Keep partial write masks; never read-modify-write an adjacent row.
module lpu_miu_gearbox import lpu_miu_cfg_pkg::*; #(parameter int V=32,DEPTH=32)(
  input logic clk_i,rst_ni,
  input logic rv,input rd_req_t ra,output logic rok,output logic retv,input logic retr,
  output logic [V*8-1:0] retdata, output logic [1:0] rerr,output logic retlast,
  output logic rqv,output rd_req_t rq,input logic rqr,input logic mrv,input rd_rsp_t mr,output logic mrr,
  input logic av,input rd_req_t a,output logic aok,input logic wv,output logic wok,
  input logic [V*8-1:0] data,input logic last,
  output logic qav,output rd_req_t qa,input logic qar,output logic qwv,output w_t qw,input logic qwr
);
  function automatic rd_req_t physical(rd_req_t v);
    rd_req_t p;
    p.addr={v.addr[63:5],5'b0};
    p.len=V==32?v.len:8'((int'(v.len)+int'(v.addr[4]))>>1);
    return p;
  endfunction
  logic room,nonempty,first_hi;logic [7:0] len,pos;
  logic [8:0] meta;
  assign rq=physical(ra);assign rqv=rv&&room;assign rok=room&&rqr;
  wire rf=retv&&retr;
  lpu_queue_fifo #(.DATA_WIDTH(9),.DEPTH(DEPTH)) u_order(.clk_i,.rst_ni,
    .enqueue_valid_i(rqv&&rqr),.enqueue_ready_o(room),.enqueue_data_i({ra.addr[4],ra.len}),
    .dequeue_valid_o(nonempty),.dequeue_ready_i(rf&&retlast),.dequeue_data_o(meta),.level_o());
  assign {first_hi,len}=meta;
  wire upper=V==16 && (pos[0]^first_hi);
  assign retv=nonempty&&mrv;assign retlast=pos==len;
  assign retdata=V==32?(V*8)'(mr.data):((upper)?(V*8)'(mr.data>>128):(V*8)'(mr.data));
  assign mrr=nonempty&&retr&&(V==32||upper||retlast);assign rerr=mr.resp;
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)pos<=0;else if(rf)pos<=retlast?0:pos+1'b1;
  logic writing,aw_done,wd_done,hi,half_pending;
  logic [127:0] lower;
  assign aok=!writing;assign wok=writing&&!wd_done&&(!qwv||qwr);
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin writing<=0;qav<=0;qwv<=0;aw_done<=0;wd_done<=0;half_pending<=0;hi<=0;end
    else begin
      if(qwv&&qwr)qwv<=0;
      if(av&&aok)begin writing<=1;qa<=physical(a);qav<=1;aw_done<=0;wd_done<=0;
        hi<=V==16&&a.addr[4];half_pending<=0;end
      if(qav&&qar)begin aw_done<=1;qav<=0;end
      if(wv&&wok)begin
        if(V==32 || hi || last)begin
          qwv<=1;qw.last<=last;half_pending<=0;
          if(V==32)begin qw.data<=256'(data);qw.strb<='1;end
          else if(hi)begin qw.data<={128'(data),lower};qw.strb<={16'hffff,{16{half_pending}}};end
          else begin qw.data<=256'(data);qw.strb<=32'hffff;end
        end else begin lower<=128'(data);half_pending<=1;end
        hi<=!hi;if(last)wd_done<=1;
      end
      if(writing&&(aw_done||(qav&&qar))&&wd_done&&(!qwv||qwr))writing<=0;
    end
  end
  initial if(V!=16&&V!=32)$fatal(1,"vector bytes");
endmodule

// The vector order FIFO supplies the leading half and the remaining vector
// count. A wide R is consumed once; both valid vectors are physically
// written on that edge, to opposite parity banks, including odd FIFO tails.
module lpu_miu_rx_pair #(parameter int V=16,DEPTH=128,localparam int A=$clog2(DEPTH))(
  input logic clk_i,input logic put,upper_only,input logic [1:0] n,
  input logic [255:0] data,input logic [A-1:0] wp,rp,output logic [V*8-1:0] first
);
  logic [V*8-1:0] even_ram[DEPTH/2],odd_ram[DEPTH/2];
  wire [V*8-1:0] lo=V==16&&upper_only?(V*8)'(data>>128):(V*8)'(data);
  wire [V*8-1:0] hi=(V*8)'(data>>128);
  wire [A-1:0] next=wp+1'b1;
  always_ff @(posedge clk_i)if(put)begin
    if(wp[0])begin odd_ram[wp[A-1:1]]<=lo;if(n==2)even_ram[next[A-1:1]]<=hi;end
    else begin even_ram[wp[A-1:1]]<=lo;if(n==2)odd_ram[wp[A-1:1]]<=hi;end
  end
  assign first=rp[0]?odd_ram[rp[A-1:1]]:even_ram[rp[A-1:1]];
  initial if(DEPTH<4||(DEPTH&(DEPTH-1))!=0||!(V inside {16,32}))$fatal(1,"pair FIFO configuration");
endmodule
