// A single physical WRITE/PRIME port shared by a group of sequential queues.
// The queues keep their original SRAMs. ARM on one primed member starts the
// entire loaded group on cycle zero (the VXM queues form one instruction).
module lpu_miu_local_program import lpu_miu_cfg_pkg::*; #(
  parameter int LANES=2, DEPTH=256, parameter bit VXM=0,
  localparam int Q=VXM?8:2
)(
  input logic clk_i,rst_ni,input iport_t [LANES-1:0] port,
  output iack_t [LANES-1:0] ack,
  output logic valid,prime,last,output logic [2:0] queue_id,
  output logic [16:0] addr,output logic [95:0] data,
  input logic sink_ready,prefix_ready,drained,fault,
  output logic run,clear,output logic [Q-1:0] clear_queue,output logic [31:0] cycle
);
  import lpu_program_load_pkg::*;
  typedef enum logic [2:0]{EMPTY,FILL,SEALED,PRIMED} phase_t;
  phase_t state[Q];
  logic [17:0] cursor[Q],limit[Q];
  int owner[Q],lane,idx,locked;
  logic second,begin_load,seal,do_prime,launch,lo,wr_fire;
  logic [Q-1:0] abort_queue;
  function automatic int decode(logic [3:0] k,logic [7:0] id);
    if(VXM)return k==PROGRAM_TARGET_VXM && id<8 ? int'(id):-1;
    if(id!=0)return -1;
    return k==PROGRAM_TARGET_SXM_TRANSPOSE?0:k==PROGRAM_TARGET_SXM_PERMUTE?1:-1;
  endfunction
  always_comb begin
    logic complete_group;
    ack='0;lane=-1;idx=0;valid=0;prime=0;last=0;queue_id=0;addr=0;data=0;
    begin_load=0;seal=0;do_prime=0;launch=0;lo=0;wr_fire=0;abort_queue='0;
    complete_group=1;
    for(int q=0;q<Q;q++)if(state[q]!=EMPTY && state[q]!=PRIMED)complete_group=0;
    for(int i=0;i<LANES;i++)begin
      int q;q=decode(port[i].d.kind,port[i].d.queue_id);
      ack[i].hit=q>=0;ack[i].executing=run;
      if(q>=0)begin
        if(!run && port[i].abort_slot && state[q]==FILL && owner[q]==i)abort_queue[q]=1;
        if((!second || locked==i) && (port[i].cmd || port[i].wr) && lane<0)begin lane=i;idx=q;end
      end
      q=decode(port[i].inspect[11:8],port[i].inspect[7:0]);
      if(q>=0)begin ack[i].status[31]=1;ack[i].status[7]=run && state[q]!=EMPTY;ack[i].status[8]=ack[i].status[7];ack[i].status[9]=!run||drained;ack[i].status[10]=fault;
        ack[i].status[2:0]=run&&state[q]!=EMPTY?3'd5:state[q]==PRIMED?3'd4:3'(state[q]);end
    end
    if(lane>=0 && !clear && !(|abort_queue) && !(|clear_queue))begin
      iport_t p;p=port[lane];queue_id=3'(idx);
      if(p.wr)begin
        ack[lane].werr=fault||run||p.d.slot||state[idx]!=FILL||owner[idx]!=lane||
           !(p.wc inside {1,2})||{1'b0,p.wa}!=cursor[idx]||cursor[idx]+p.wc>limit[idx];
        addr=p.wa+17'(second);data=second?p.wd[128+:96]:p.wd[0+:96];
        last=18'(addr)+1'b1==limit[idx];valid=!ack[lane].werr;
        ack[lane].wready=ack[lane].werr||(sink_ready&&(second||p.wc==1));
        lo=valid&&sink_ready&&!second&&p.wc==2;
        wr_fire=valid&&ack[lane].wready;
      end else begin
        ack[lane].ready=1;
        if(p.d.slot||run||fault)ack[lane].err=1;
        else case(p.d.opcode)
          LOAD_IMEM:begin
            ack[lane].err=state[idx]!=EMPTY||p.d.fmt128||p.d.words==0||
              int'(p.d.base)+int'(p.d.words)>DEPTH;
            begin_load=!ack[lane].err;
          end
          SEAL_SLOT:begin ack[lane].err=state[idx]!=FILL||cursor[idx]!=limit[idx];seal=!ack[lane].err;end
          PRIME_SLOT:begin ack[lane].err=state[idx]!=SEALED;
            valid=!ack[lane].err;prime=1;ack[lane].ready=ack[lane].err||sink_ready;do_prime=valid&&sink_ready;end
          ARM_SLOT_SWAP:begin ack[lane].err=state[idx]!=PRIMED||!complete_group;
            ack[lane].ready=ack[lane].err||prefix_ready;launch=!ack[lane].err&&prefix_ready;end
          default:ack[lane].err=1;
        endcase
      end
    end
  end
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      run<=0;clear<=0;clear_queue<='0;cycle<=0;second<=0;locked<=0;
      for(int q=0;q<Q;q++)begin state[q]<=EMPTY;cursor[q]<=0;limit[q]<=0;owner[q]<=0;end
    end else begin
      clear<=0;clear_queue<=abort_queue;
      for(int q=0;q<Q;q++)if(abort_queue[q])begin
        state[q]<=EMPTY;if(second&&owner[q]==locked)second<=0;
      end
      if(run&&drained&&!fault)begin
        run<=0;second<=0;clear<=1;cycle<=0;
        for(int q=0;q<Q;q++)state[q]<=EMPTY;
      end else begin
        if(begin_load)begin state[idx]<=FILL;owner[idx]<=lane;cursor[idx]<={1'b0,port[lane].d.base};
          limit[idx]<=18'(port[lane].d.base)+port[lane].d.words;end
        if(lo)begin second<=1;locked<=lane;end
        if(wr_fire)begin second<=0;cursor[idx]<=cursor[idx]+port[lane].wc;end
        if(seal)state[idx]<=SEALED;
        if(do_prime)state[idx]<=PRIMED;
        if(launch)begin cycle<=0;run<=1;end else if(run)cycle<=cycle+1;
      end
    end
  end
endmodule
