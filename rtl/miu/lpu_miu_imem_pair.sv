// Slot-local physical store. Consecutive instruction addresses go to opposite
// parity banks (two real writes/edge). Fetch never observes an unsealed slot.
module lpu_miu_imem_pair #(
  parameter int WIDTH=96, DEPTH=1024,
  parameter bit PINGPONG=lpu_miu_cfg_pkg::ENABLE_IMEM_PINGPONG,
  localparam int S=PINGPONG?2:1
)(
  input logic clk_i,rst_ni,
  input logic begin_i,target, input logic [16:0] base_i,input logic [15:0] words_i,
  input logic wr,input logic [16:0] addr,input logic [1:0] count,input logic [255:0] data,
  output logic wr_ready, input logic seal,prime,abort_i,
  input logic swap,dependencies_ready,safe_edge,release_active,
  output logic swapped,active,active_valid,output logic [1:0] primed,fault,
  input logic fetch,input logic [16:0] fetch_addr,output logic fetch_valid,fetch_error,
  output logic [WIDTH-1:0] fetch_data
);
  localparam int A=DEPTH<=2?1:$clog2((DEPTH+1)/2);
  logic [WIDTH-1:0] even_mem[S][(DEPTH+1)/2],odd_mem[S][(DEPTH+1)/2];
  logic [17:0] first[S],tail[S],limit[S];
  logic [S-1:0] loading,sealed_q;
  wire s=PINGPONG&&target;
  wire writable=int'(target)<S && (!active_valid||s!=active);
  wire legal=loading[s]&&!fault[s]&&{1'b0,addr}==tail[s]&&count inside {1,2} &&
             tail[s]+count<=limit[s];
  assign wr_ready=writable&&loading[s]&&!abort_i;
  wire valid_swap=writable&&primed[s]&&!fault[s]&&!abort_i&&!begin_i&&!wr&&
                  dependencies_ready&&safe_edge;
  logic [WIDTH-1:0] rd_q;logic rd_v,rd_bad;
  wire fetch_slot=(swap&&valid_swap)?s:active;
  wire rd_ok=((swap&&valid_swap)||active_valid)&&
             {1'b0,fetch_addr}>=first[fetch_slot]&&{1'b0,fetch_addr}<limit[fetch_slot];
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin active<=0;active_valid<=0;primed<=0;fault<=0;swapped<=0;
      loading<=0;sealed_q<=0;rd_v<=0;rd_bad<=0;fetch_valid<=0;fetch_error<=0;end
    else begin
      swapped<=0;rd_v<=fetch;rd_bad<=fetch&&!rd_ok;
      fetch_valid<=rd_v&&!rd_bad;fetch_error<=rd_bad;fetch_data<=rd_q;
      if(fetch&&rd_ok)rd_q<=fetch_addr[0]?odd_mem[fetch_slot][A'(fetch_addr>>1)]:
                                               even_mem[fetch_slot][A'(fetch_addr>>1)];
      if(release_active&&safe_edge)active_valid<=0;
      if(writable)begin
        if(abort_i)begin fault[s]<=1;loading[s]<=0;primed[s]<=0;sealed_q[s]<=0;end
        else if(begin_i)begin
          logic ok;ok=words_i!=0&&int'(base_i)+int'(words_i)<=DEPTH;
          first[s]<={1'b0,base_i};tail[s]<={1'b0,base_i};limit[s]<=18'(base_i)+words_i;
          loading[s]<=ok;fault[s]<=!ok;primed[s]<=0;sealed_q[s]<=0;
        end else if(wr&&wr_ready)begin
          if(!legal)begin fault[s]<=1;loading[s]<=0;end
          else begin
            if(addr[0])begin odd_mem[s][A'(addr>>1)]<=data[0+:WIDTH];
              if(count==2)even_mem[s][A'((int'(addr)+1)>>1)]<=data[128+:WIDTH];end
            else begin even_mem[s][A'(addr>>1)]<=data[0+:WIDTH];
              if(count==2)odd_mem[s][A'(addr>>1)]<=data[128+:WIDTH];end
            tail[s]<=tail[s]+count;
          end
        end else if(seal)begin
          if(!loading[s]||tail[s]!=limit[s]||fault[s])fault[s]<=1;
          else sealed_q[s]<=1;
          loading[s]<=0;
        end else if(prime)begin if(sealed_q[s]&&!fault[s])primed[s]<=1;else fault[s]<=1;end
        else if(swap&&valid_swap)begin
          active<=s;active_valid<=1;swapped<=1;primed[s]<=0;sealed_q[s]<=0;
        end
      end
    end
  end
endmodule
