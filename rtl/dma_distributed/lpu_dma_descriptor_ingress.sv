// One ordered descriptor SRAM/TCM channel per class. Direct Push shares the
// same lane FIFO. The first D word reserves a full entry until the second.
module lpu_dma_descriptor_ingress import lpu_dma_abi_pkg::*; #(
  parameter int N=4,BEATS=1,DEPTH=8,PORTS=1,localparam int A=N>1?$clog2(N):1
)(
  input logic [PORTS-1:0] push_valid,input logic [PORTS-1:0][2:0] push_lane,
  input logic [PORTS-1:0][255:0] push_data,output logic [PORTS-1:0] push_ready,
  input logic [N-1:0] push_room,output logic [N-1:0] reserve,
  output logic isolated,
  input logic clk_i,rst_ni,input logic [N-1:0] pending,
  input logic [N-1:0][63:0] addr,output logic [N-1:0] fetched,valid,bad,
  output logic [N-1:0][BEATS*256-1:0] descriptor,input logic [N-1:0] consume,
  output logic req_valid,input logic req_ready,output rd_req_t req,
  input logic rsp_valid,output logic rsp_ready,input rd_rsp_t rsp
);
  logic [N-1:0] room,inflight,post;
  logic [N-1:0][BEATS*256-1:0] posted;
  for(genvar p=0;p<PORTS;p++)begin:g_push
    localparam int K=N/PORTS;
    logic partial;
    logic [2:0] lane;
    logic [255:0] lo;
    wire [2:0] dest=push_lane[p];
    wire fire=push_valid[p]&&push_ready[p];
    assign push_ready[p]=rst_ni && !isolated && dest<K &&
      (partial?dest==lane:(room[p*K+dest]&&push_room[p*K+dest]));
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin partial<=0;lane<=0;lo<=0;end
      else if(fire && BEATS==2)begin
        partial<=!partial;
        if(!partial)begin lo<=push_data[p];lane<=dest;end
      end
    for(genvar j=0;j<K;j++)begin
      assign reserve[p*K+j]=fire&&!partial&&dest==j;
      assign post[p*K+j]=fire&&(BEATS==1||partial)&&dest==j;
      if(BEATS==1)assign posted[p*K+j]=push_data[p];
      else assign posted[p*K+j]={push_data[p],lo};
    end
  end
  logic [A-1:0] rr,offer,owner,pick;logic found,space,ordered,second,err;
  logic [255:0] lower;wire af=req_valid&&req_ready,rf=rsp_valid&&rsp_ready;
  wire complete=rf&&rsp.last;
  always_comb begin
    found=0;pick=0;
    for(int k=0;k<N;k++)begin
      int i;i=int'(rr)+k;if(i>=N)i-=N;
      if(!found&&!isolated&&pending[i]&&room[i]&&!inflight[i])begin found=1;pick=A'(i);end
    end
  end
  lpu_fifo #(.DEPTH(N),.DATA_WIDTH(A)) tickets(.clk_i,.rst_ni,.enqueue_valid_i(af),.enqueue_ready_o(space),
    .enqueue_data_i(offer),.dequeue_valid_o(ordered),.dequeue_ready_i(complete),.dequeue_data_o(owner),.level_o());
  assign rsp_ready=ordered&&room[owner];
  for(genvar i=0;i<N;i++)begin:g_ring
    wire [BEATS*256-1:0] assembled;
    if(BEATS==1)assign assembled=rsp.data;else assign assembled={rsp.data,lower};
    // A failed TCM read carries no trusted routing/credit identity.
    wire corrupt=err||rsp.resp!=0||second!=(BEATS==2);
    assign fetched[i]=complete&&owner==i;
    lpu_fifo #(.DEPTH(DEPTH),.DATA_WIDTH(BEATS*256+1)) descriptors(.clk_i,.rst_ni,
      .enqueue_valid_i(fetched[i]||post[i]),.enqueue_ready_o(room[i]),
      .enqueue_data_i(post[i]?{1'b0,posted[i]}:{corrupt,corrupt?'0:assembled}),
      .dequeue_valid_o(valid[i]),.dequeue_ready_i(consume[i]),.dequeue_data_o({bad[i],descriptor[i]}),.level_o());
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin isolated<=0;inflight<=0;rr<=0;req_valid<=0;offer<=0;req<='0;second<=0;err<=0;end
    else begin
      if(!req_valid&&found&&space)begin
        offer<=pick;req_valid<=1;req<='{addr:addr[pick],len:8'(BEATS-1)};inflight[pick]<=1;
        rr<=pick==N-1?0:pick+1'b1;
      end
      if(af)req_valid<=0;
      if(rsp_valid&&!ordered)isolated<=1;
      if(rf)begin
        if(rsp.last!=(BEATS==1||second))isolated<=1;
        if(!second)lower<=rsp.data;
        second<=!rsp.last;err<=!rsp.last&&(err||second||rsp.resp!=0);
        if(rsp.last)inflight[owner]<=0;
      end
    end
  initial if(!(BEATS inside {1,2})||N<2||DEPTH<8)$fatal(1,"descriptor fetch geometry");
endmodule
