// Control records and clocks live in the owning hemisphere. No queue head,
// controller CE or scheduler clock crosses the hemisphere boundary.
module lpu_qctl_station import lpu_qctl_pkg::*; #(
  parameter int H=0,R=0,N=R==6?18:16
)(
  input logic clk_i,rst_ni,input lpu_dma_abi_pkg::qout_t cfg,
  input control_t ctl,input load_t load,input logic [23:0] posted,
  input progress_t serial,
  input logic [N-1:0] mask,sync_i,notify_ready,retired,
  output logic [N-1:0] active,ce,primed,done,waiting,sync_ready,notify_v,packet,fire,
  output logic [N-1:0][31:0] cycles,wait_tag,ordinal,
  input logic [1:0] qwrite,qlast,input logic [1:0][7:0] qid,
  input logic [1:0][8:0] qaddr,input logic [1:0][95:0] qdata,
  output logic [1:0] wrote,
  output feedback_t fb
);
  logic [N-1:0] arrived,bound,barrier,offer_pending,matching,errors,ack,write_ok;
  logic [N-1:0][7:0] codes;
  logic [N-1:0] quiescent;
  logic [N-1:0][4:0] owner,seen,used;
  wire clear_i=cfg.clear_epoch;
  for(genvar k=0;k<N;k++)begin:g_local
    localparam int Q=global_qid(H,R,k), L=Q%2;
    logic [95:0] records[16];
    logic [15:0] written;
    logic [4:0] count,received;
    logic [8:0] base_addr;
    logic [3:0] head;
    logic [63:0] generation;
    logic [31:0] cycle_count,tag,static_tag;
    logic [4:0] source;
    logic [4:0] pending;
    logic [3:0] tokens,ep_code;
    logic local_fault,ep_fault,is_dma;
    wire [95:0] word=records[head];
    wire [3:0] successor=head+4'd1;
    wire step_allowed=5'(head)+1==count ||
      (written[successor] && records[successor][31:0]>word[31:0]);
    wire part=load.pv && load.qid==Q;
    wire dma=qwrite[L] && qid[L]==Q;
    wire fallback=load.lv && load.qid==Q;
    wire [8:0] index=dma?qaddr[L]-base_addr:9'(load.offset);
    wire [95:0] data=dma?qdata[L]:load.data;
    wire op_ok=data[63:36]==0 && (data[35:32]==QCTL_OPCODE_WAIT_EVENT ||
        ((data[35:32] inside {QCTL_OPCODE_SYNC,QCTL_OPCODE_NOTIFY})&&data[95:64]==0)||
        (data[35:32]==QCTL_OPCODE_MEM_PACKET&&Q<208&&data[95:64]!=0));
    // CSR may write in arbitrary offset order. IDMA writes consecutive records.
    wire [3:0] prev_idx=4'(index-1),next_idx=4'(index+1);
    wire order_ok=(index==0||!written[prev_idx]||records[prev_idx][31:0]<=data[31:0])&&
      (index+1>=count||!written[next_idx]||records[next_idx][31:0]>=data[31:0]);
    wire legal=cfg.load_mode && active[k] && cfg.gen==generation && index<count &&
      !written[index[3:0]] && op_ok && order_ok && !(dma&&fallback) &&
      (received==0 || is_dma==dma) && (!dma || (index==received && qlast[L]==(index+1==count)));
    assign write_ok[k]=dma && legal;
    assign owner[k]=source;
    wire inbound=bound[k] && posted[source];
    wire accept_static=inbound&&serial[source]==seen[k]+1&&seen[k]<16;
    wire compat=offer_pending[k]&&word[95:64]==tag;
    // A future phase can arrive while an earlier ordinary WAIT still owns
    // this head. The static and phase tag sets must be disjoint per queue.
    wire direct=pending!=0 && word[95:64]==static_tag && !compat;
    wire consume_direct=direct&&fire[k];
    wire release_token=arrived[k]&&!ctl.barrier&&tokens!=0;
    wire ack_token=sync_i[k]&&sync_ready[k];
    assign sync_ready[k]=active[k]&&!ctl.barrier&&!errors[k]&&(tokens<8||release_token);
    assign cycles[k]=cycle_count;
    assign wait_tag[k]=word[95:64];
    assign matching[k]=!offer_pending[k] || (compat&&waiting[k]);
    assign ack[k]=!offer_pending[k] || (compat&&fire[k]);
    assign quiescent[k]=pending==0&&!accept_static&&!offer_pending[k];
    assign errors[k]=local_fault||ep_fault;
    assign codes[k]=ep_fault?{4'h6,ep_code}:8'h41;
    always_ff @(posedge clk_i or negedge rst_ni) begin
      if(!rst_ni)begin
        seen[k]<=0;used[k]<=0;
        written<=0;received<=0;count<=0;cycle_count<=0;tokens<=0;
        local_fault<=0;barrier[k]<=0;bound[k]<=0;source<=0;pending<=0;offer_pending[k]<=0;
      end else if(clear_i)begin
        seen[k]<=0;used[k]<=0;
        written<=0;received<=0;count<=0;cycle_count<=0;tokens<=0;
        local_fault<=0;barrier[k]<=0;bound[k]<=0;source<=0;pending<=0;offer_pending[k]<=0;
      end else begin
        if(part)begin
          written<=0;received<=0;count<=load.count;base_addr<=load.base_addr;
          cycle_count<=0;tokens<=0;
        end else begin
          if(ce[k])cycle_count<=cycle_count+1;
          tokens<=tokens+4'(ack_token)-4'(release_token);
        end
        if(dma||fallback)begin
          if(!legal)local_fault<=1;
          else begin
            records[index[3:0]]<=data;written[index[3:0]]<=1;received<=received+1;is_dma<=dma;
          end
        end
        if(cfg.bind_barrier)barrier[k]<=mask[k];
        if(cfg.bind_route&&mask[k])begin
          if(bound[k])local_fault<=1;
          else begin bound[k]<=1;source<=cfg.producer;static_tag<=cfg.tag;end
        end
        if(inbound&&serial[source]>seen[k]&&!accept_static)local_fault<=1;
        if(accept_static)seen[k]<=serial[source];
        if(consume_direct)used[k]<=used[k]+1;
        if(accept_static&&!consume_direct&&pending>=16)local_fault<=1;
        else pending<=pending+5'(accept_static)-5'(consume_direct);
        if(ctl.offer&&mask[k])begin
          if(bound[k]&&cfg.tag==static_tag)local_fault<=1;
          else begin tag<=cfg.tag;offer_pending[k]<=1;end
        end
        else if(fire[k]&&compat)offer_pending[k]<=0;
        if(ctl.barrier && ((notify_v[k] && barrier[k]) || (arrived[k]&&!barrier[k])))local_fault<=1;
      end
    end
    lpu_qctl_endpoint ep(
      .clk_i,.rst_ni,.clear_i,.run_i(cfg.run),.configure_valid_i(part),
      .configure_count_i(load.count),.configure_generation_i(load.gen),
      .store_head_index_o(head),.store_head_generation_o(generation),
      .store_loaded_i(received==count),.store_head_valid_i(written[head]),
      .store_head_record_i(word),.store_head_error_i(1'b0),.store_step_allowed_i(step_allowed),
      .scheduler_cycle_i(cycle_count),.scheduler_counter_ce_o(ce[k]),
      .event_valid_i(direct || (compat&&(!ctl.phase_mode||ctl.commit))),
      .event_tag_i(word[95:64]),.event_wait_o(waiting[k]),.event_consume_o(fire[k]),
      .sync_arrive_valid_o(arrived[k]),.sync_release_valid_i(ctl.barrier?(barrier[k]&&ctl.winner!=255):release_token),
      .notify_valid_o(notify_v[k]),.notify_ready_i(ctl.barrier?(ctl.winner==Q):notify_ready[k]),
      .mem_packet_valid_o(packet[k]),.mem_packet_ordinal_o(ordinal[k]),.mem_packet_retired_i(retired[k]),
      .configured_o(active[k]),.primed_o(primed[k]),.done_o(done[k]),.fault_o(ep_fault),.fault_code_o(ep_code));
  end
  always_comb begin
    fb='0;fb.all_match=&matching;fb.consumes=&ack;
    fb.delivered='1;fb.consumed='1;
    fb.primed=&(primed|~active);fb.idle=&(done|~active) && &quiescent;
    fb.arrived=&(arrived|~barrier);wrote=0;
    for(int i=0;i<N;i++)begin
      int id;id=global_qid(H,R,i);
      if(bound[i])begin
        if(seen[i]<fb.delivered[owner[i]])fb.delivered[owner[i]]=seen[i];
        if(used[i]<fb.consumed[owner[i]])fb.consumed[owner[i]]=used[i];
      end
      if(write_ok[i])wrote[id%2]=1;
      if(notify_v[i]&&!barrier[i]&&(!fb.nominee_valid||
        priority_rank(8'(id),ctl.pivot)<priority_rank(fb.nominee,ctl.pivot)))begin
        fb.nominee_valid=1;fb.nominee=8'(id);
      end
      if(errors[i]&&!fb.error)begin fb.error=1;fb.error_qid=8'(id);fb.error_code=codes[i];end
    end
  end
endmodule
