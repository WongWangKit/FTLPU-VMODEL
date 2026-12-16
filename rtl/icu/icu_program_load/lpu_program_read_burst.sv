// Per-chain ordered I-AXI reader. All requests on one physical port use one
// ID. Tags here identify the image, not the port or the external AXI ID.
module lpu_program_read_burst import lpu_miu_cfg_pkg::*; #(
  parameter int OUTSTANDING=8, RX=128
)(
  input logic clk_i,rst_ni,abort_i,
  input logic start_i,output logic ready_o,input logic [63:0] src_i,input logic [31:0] bytes_i,
  input logic [7:0] id_i,output logic [7:0] id_o,fault_tag_o,
  output logic ar_o,input logic ar_ready_i,output rd_req_t req_o,
  input logic r_i,output logic r_ready_o,input rd_rsp_t rsp_i,
  output logic valid_o,input logic ready_i,output logic [255:0] data_o,
  output logic [31:0] keep_o,output logic last_o,output logic fault_o,idle_o,isolated_o,
  output logic [31:0] remaining_o
);
  localparam int AW=$clog2(RX);
  typedef struct packed {
    logic [7:0] id;
    logic [4:0] skip;
    logic [5:0] beats,tail;
    logic image_end;
  } ticket_t;
  typedef struct packed {
    logic [7:0] id;
    logic last;
    logic [5:0] useful;
    logic [255:0] data;
  } beat_t;
  initial if(!(OUTSTANDING inside {1,4,8,16}) || !(RX inside {64,128}))
    $fatal(1,"unsupported I-AXI geometry");

  logic [63:0] addr;
  logic [31:0] remain;
  logic [4:0] skip;
  logic [7:0] tag;
  logic [AW:0] reserved,stored;
  logic held,ordered,room;
  logic [5:0] offset;
  wire [32:0] span=33'(remain)+skip;
  wire [31:0] beats=32'((span+31)>>5);
  wire [5:0] n=6'(burst_beats(addr,beats));
  wire [31:0] delta=32'(n)*32-32'(skip);
  wire final_ar=beats==n;
  wire ticket_t offer='{tag,skip,n,(final_ar&&span[4:0]!=0)?6'(span[4:0]):6'd32,final_ar};
  ticket_t head;
  // No other producer can consume request or RX credit while AR stalls.
  // Keep both the address and the reservation even after a local abort.
  wire stop=abort_i||isolated_o;
  wire af=ar_o&&ar_ready_i;
  wire rf=r_i&&r_ready_o;
  wire end_burst=ordered&&offset+1'b1==head.beats;
  wire malformed=rf&&(!ordered||rsp_i.last!=end_burst);
  assign fault_o=malformed||(rf&&rsp_i.resp!=0);
  assign fault_tag_o=ordered?head.id:0;
  assign ar_o=held||(!stop&&remain!=0&&room&&int'(reserved)+int'(n)<=RX);
  assign req_o='{addr,8'(n)-8'd1};
  assign ready_o=!stop&&(remain==0||(af&&final_ar));
  assign r_ready_o=1'b1;
  assign idle_o=!ordered&&!ar_o&&remain==0&&stored==0;
  lpu_fifo #(.DATA_WIDTH($bits(ticket_t)),.DEPTH(OUTSTANDING)) tickets(
    .clk_i,.rst_ni,.enqueue_valid_i(af),.enqueue_ready_o(room),.enqueue_data_i(offer),
    .dequeue_valid_o(ordered),.dequeue_ready_i(rf&&end_burst),.dequeue_data_o(head),.level_o());

  // Ordered RX memory with synchronous read-ahead, explicit write-through
  // for the empty and last-pop cases. Prefetch never returns credit.
  beat_t rx[RX],front;
  logic [AW-1:0] wp,rp;
  wire [4:0] shift=offset==0?head.skip:0;
  wire [5:0] useful=(end_burst?head.tail:6'd32)-6'(shift);
  wire beat_t incoming='{head.id,head.image_end&&end_burst,useful,rsp_i.data>>(8*shift)};
  wire push=rf&&ordered&&!stop&&!fault_o;
  wire pop=valid_o&&ready_i;
  wire [AW-1:0] next_rp=rp+AW'(pop);
  assign valid_o=stored!=0&&!stop;
  assign {id_o,last_o,data_o}={front.id,front.last,front.data};
  assign keep_o='1>>(32-front.useful);
  always_ff @(posedge clk_i) begin
    if(push)rx[wp]<=incoming;
    if(push&&next_rp==wp)front<=incoming;
    else front<=rx[next_rp];
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      addr<=0;remain<=0;skip<=0;tag<=0;held<=0;offset<=0;isolated_o<=0;
      wp<=0;rp<=0;stored<=0;reserved<=0;remaining_o<=0;
    end else begin
      if(malformed)isolated_o<=1;
      held<=ar_o&&!ar_ready_i;
      if(stop&&(!ar_o||af))remain<=0;
      else if(start_i&&ready_o)begin
        addr<={src_i[63:5],5'd0};skip<=src_i[4:0];remain<=bytes_i;tag<=id_i;
      end else if(af)begin
        addr<=addr+64'(n)*32;skip<=0;remain<=final_ar?0:remain-delta;
      end
      if(rf&&ordered)offset<=end_burst?0:offset+1'b1;
      if(stop)begin
        // New work remains inhibited until the accepted tickets drain.
        wp<=0;rp<=0;stored<=0;reserved<=0;remaining_o<=0;
      end else begin
        if(push)wp<=wp+1'b1;
        rp<=next_rp;
        stored<=stored+int'(push)-int'(pop);
        reserved<=reserved+(af?int'(n):0)-int'(pop);
        remaining_o<=remaining_o+((start_i&&ready_o)?bytes_i:0)-(pop?32'(front.useful):0);
      end
    end
endmodule
