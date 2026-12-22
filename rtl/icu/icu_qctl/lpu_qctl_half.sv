module lpu_qctl_half import lpu_qctl_pkg::*; #(parameter int H=0)(
  input logic clk_i,rst_ni,input lpu_dma_abi_pkg::qout_t cfg,
  input control_t ctl,input load_t load,
  input logic [113:0] sync_i,notify_ready,retired,
  output logic [113:0] active,ce,primed,done,waiting,sync_ready,notify_v,packet,fire,
  output logic [113:0][31:0] cycles,wait_tag,ordinal,
  input logic [1:0] qwrite,qlast,input logic [1:0][7:0] qid,
  input logic [1:0][8:0] qaddr,input logic [1:0][95:0] qdata,
  output logic [1:0] wrote,output feedback_t fb
);
  feedback_t state[7];
  wire [6:0][1:0] accepted;
  logic [23:0] hop[7],branch[7],forward_mask[7];
  progress_t serial[7],delivered[7],consumed[7];
  for(genvar s=0;s<7;s++)begin:g_station
    localparam int N=s==6?18:16;
    wire [N-1:0] mask,lsync,lrdy,lret;
    wire [N-1:0] act,lce,lprim,ldone,lwait,lsr,lnv,lpack,lfire;
    wire [N-1:0][31:0] lc,lt,lo;
    for(genvar k=0;k<N;k++)begin:g_map
      localparam int Q=global_qid(H,s,k), A=local_qid(Q);
      assign mask[k]=cfg.mask[Q];
      assign {lsync[k],lrdy[k],lret[k]}={sync_i[A],notify_ready[A],retired[A]};
      assign {active[A],ce[A],primed[A],done[A],waiting[A],sync_ready[A],notify_v[A],packet[A],fire[A]}=
        {act[k],lce[k],lprim[k],ldone[k],lwait[k],lsr[k],lnv[k],lpack[k],lfire[k]};
      assign {cycles[A],wait_tag[A],ordinal[A]}={lc[k],lt[k],lo[k]};
    end
    wire [23:0] upstream;
    wire progress_t previous_seq,next_ack,next_credit;
    if(s==0)begin assign upstream=ctl.posted;assign previous_seq=ctl.serial;end
    else begin assign upstream=hop[s-1];assign previous_seq=serial[s-1];end
    if(s==6)begin assign next_ack='1;assign next_credit='1;end
    else begin assign next_ack=delivered[s+1];assign next_credit=consumed[s+1];end
    if(s==6)assign forward_mask[s]=branch[s];
    else assign forward_mask[s]=branch[s]|forward_mask[s+1];
    // One physically reserved lane per source; no message can be refused after
    // admission. Forward only as far as the last participating station.
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin hop[s]<=0;branch[s]<=0;end
      else if(cfg.clear_epoch)begin hop[s]<=0;branch[s]<=0;end
      else begin
        hop[s]<=upstream&forward_mask[s];
        if(cfg.bind_route&&cfg.producer<24)branch[s][cfg.producer]<=|mask;
      end
    // Cumulative sequence both ways. Idempotent ACK levels use separate
    // wires from credit; absent destinations do not participate in the min.
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin serial[s]<=0;delivered[s]<='1;consumed[s]<='1;end
      else if(cfg.clear_epoch)begin serial[s]<=0;delivered[s]<='1;consumed[s]<='1;end
      else begin
        for(int p=0;p<24;p++)if(upstream[p]&&forward_mask[s][p])serial[s][p]<=previous_seq[p];
        for(int p=0;p<24;p++)begin
          if(s<6 && (forward_mask[s][p]&&!branch[s][p]) && next_ack[p]==31)begin
            delivered[s][p]<=0;consumed[s][p]<=0;
          end else begin
            delivered[s][p]<=state[s].delivered[p]<next_ack[p]?state[s].delivered[p]:next_ack[p];
            consumed[s][p]<=state[s].consumed[p]<next_credit[p]?state[s].consumed[p]:next_credit[p];
          end
        end
      end
    lpu_qctl_station #(.H(H),.R(s)) station(
      .clk_i,.rst_ni,.cfg,.ctl,.load,.posted(hop[s]&branch[s]),.serial(serial[s]),.mask,
      .sync_i(lsync),.notify_ready(lrdy),.retired(lret),
      .active(act),.ce(lce),.primed(lprim),.done(ldone),.waiting(lwait),
      .sync_ready(lsr),.notify_v(lnv),.packet(lpack),.fire(lfire),
      .cycles(lc),.wait_tag(lt),.ordinal(lo),.qwrite,.qlast,.qid,.qaddr,.qdata,
      .wrote(accepted[s]),.fb(state[s]));
  end
  always_comb begin
    fb='0;fb.arrived=1;fb.all_match=1;fb.consumes=1;fb.primed=1;fb.idle=1;wrote=0;
    fb.delivered=delivered[0];fb.consumed=consumed[0];
    for(int i=0;i<7;i++)begin
      wrote|=accepted[i];
      fb.arrived&=state[i].arrived;fb.all_match&=state[i].all_match;
      fb.consumes&=state[i].consumes;fb.primed&=state[i].primed;
      fb.idle&=state[i].idle&&!(|hop[i]);
      if(state[i].error&&!fb.error)begin
        fb.error=1;fb.error_qid=state[i].error_qid;fb.error_code=state[i].error_code;
      end
      if(state[i].nominee_valid&&(!fb.nominee_valid||
        priority_rank(state[i].nominee,ctl.pivot)<priority_rank(fb.nominee,ctl.pivot)))begin
        fb.nominee_valid=1;fb.nominee=state[i].nominee;
      end
    end
  end
endmodule
