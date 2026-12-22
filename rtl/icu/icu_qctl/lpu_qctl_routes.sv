// Shared coordination is confined to partition writes, reduction of two
// half-status records, and synchronous release. No runtime tag search here.
module lpu_qctl_routes import lpu_qctl_pkg::*; #(
  parameter int BANKS=104,MXMS=2
)(
  input logic clk_i,rst_ni,input lpu_dma_abi_pkg::qout_t cfg,
  input logic [227:0] active,input logic phase_mode,receipt_ready,
  input logic [23:0] complete_valid,complete_failed,
  input logic [23:0][7:0] complete_id,
  input logic [23:0] reserve_valid,input logic [23:0][7:0] reserve_id,
  output logic [23:0] credit_ready,output logic route_idle,
  input feedback_t fb[2],output control_t ctl,output load_t load,
  output logic partition_ready,load_ready,event_ready,receipt_valid,
  output logic [63:0] receipt_generation,receipt_cycle,output logic [31:0] receipt_tag,
  output logic primed,done,fault,output logic [7:0] fault_code,fault_qid
);
  wire manager_idle,manager_error,valid,kind;
  wire [3:0] detail;
  logic [63:0] epoch,wall;
  logic [23:0] bound;
  logic [23:0][5:0] signal_num;
  logic busy;
  wire profile_ok=cfg.queue_id<208?(cfg.queue_id%104<BANKS):(cfg.queue_id%2<MXMS);
  assign load.pv=valid&&!kind&&profile_ok;
  assign load.lv=valid&&kind;
  assign load.base_addr=cfg.base_idx;
  lpu_qctl_load_manager directory(.clk_i,.rst_ni,.clear_i(cfg.clear_epoch),.load_mode_i(cfg.load_mode),
    .partition_valid_i(cfg.pv),.partition_ready_o(partition_ready),.partition_queue_i(cfg.queue_id),
    .partition_base_i(cfg.base_idx),.partition_count_i(cfg.count),.partition_generation_i(cfg.gen),
    .load_valid_i(cfg.lv),.load_ready_o(load_ready),.load_address_i(cfg.word_addr),.load_data_i(cfg.word_data),
    .relay_packet_valid_o(valid),.relay_packet_ready_i(1'b1),.relay_packet_kind_o(kind),
    .relay_packet_queue_o(load.qid),.relay_packet_offset_o(load.offset),.relay_packet_count_o(load.count),
    .relay_packet_generation_o(load.gen),.relay_packet_record_o(load.data),
    .idle_o(manager_idle),.fault_o(manager_error),.fault_code_o(detail));
  logic [7:0] first_error,first_qid;
  wire both_match=fb[0].all_match&&fb[1].all_match;
  wire both_consume=fb[0].consumes&&fb[1].consumes;
  wire arrived=fb[0].arrived&&fb[1].arrived;
  assign fault=manager_error||first_error!=0||fb[0].error||fb[1].error;
  assign fault_code=first_error!=0?first_error:manager_error?{4'h1,detail}:
      fb[0].error?fb[0].error_code:fb[1].error_code;
  assign fault_qid=first_error!=0?first_qid:manager_error?cfg.queue_id:
      fb[0].error?fb[0].error_qid:fb[1].error_qid;
  assign primed=manager_idle&&!fault&&fb[0].primed&&fb[1].primed;
  assign done=fb[0].idle&&fb[1].idle&&route_idle&&!fault;
  assign event_ready=cfg.gen<epoch || (!fault&&!busy&&!receipt_valid);
  wire incoming=cfg.event_v&&event_ready;
  wire mask_bad=cfg.mask==0|||(cfg.mask&~active);
  assign ctl.offer=incoming&&cfg.gen==epoch&&!mask_bad;
  wire east_first=!fb[1].nominee_valid||(fb[0].nominee_valid&&
    priority_rank(fb[0].nominee,ctl.pivot)<priority_rank(fb[1].nominee,ctl.pivot));
  wire [7:0] selected=east_first?fb[0].nominee:fb[1].nominee;
  // Only a matching descriptor spends this source's reserved slot. Ordered
  // CQ retirement and the immutable epoch binding imply its round number.
  // ACK settles delivery, never mailbox capacity. A held/repeated progress
  // report is not another consumed round.
  progress_t accepted,published,acked,returned;
  wire progress_t delivery=merge_round(fb[0].delivered,fb[1].delivered);
  wire progress_t use_round=merge_round(fb[0].consumed,fb[1].consumed);
  logic [23:0] capture,debit,invalid,debt;
  logic [31:0] stale_count;
  for(genvar i=0;i<24;i++)begin:g_credit
    wire selected_src=bound[i]&&reserve_id[i]=={2'b10,signal_num[i]};
    assign credit_ready[i]=!selected_src||accepted[i]-returned[i]<5'd16;
    assign debit[i]=selected_src&&reserve_valid[i]&&credit_ready[i];
    assign capture[i]=bound[i]&&complete_valid[i]&&complete_id[i]=={2'b10,signal_num[i]};
    assign invalid[i]=(selected_src&&reserve_valid[i]&&!credit_ready[i])||
      (capture[i]&&(accepted[i]==published[i]&&!debit[i]||published[i]>=16))||
      (bound[i]&&delivery[i]!=31&&(delivery[i]>published[i]||use_round[i]>delivery[i]));
    assign debt[i]=accepted[i]!=returned[i]||acked[i]!=published[i];
    always_ff @(posedge clk_i or negedge rst_ni)begin
      if(!rst_ni)begin accepted[i]<=0;published[i]<=0;acked[i]<=0;returned[i]<=0;end
      else if(cfg.clear_epoch)begin accepted[i]<=0;published[i]<=0;acked[i]<=0;returned[i]<=0;end
      else begin
        if(debit[i])accepted[i]<=accepted[i]+1;
        if(capture[i]&&!invalid[i])published[i]<=published[i]+1;
        if(bound[i]&&!invalid[i]&&delivery[i]!=31)begin
          if(delivery[i]>acked[i])acked[i]<=delivery[i];
          if(use_round[i]>returned[i])returned[i]<=use_round[i];
        end
      end
    end
  end
  assign route_idle=!(|debt)&&!(|debit)&&!(|ctl.posted)&&!receipt_valid&&!busy;
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)stale_count<=0;
    else if(incoming&&cfg.gen<epoch)stale_count<=stale_count+1;
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      first_error<=0;first_qid<=0;epoch<=0;wall<=0;busy<=0;bound<=0;ctl.serial<=0;
      receipt_valid<=0;receipt_cycle<=0;receipt_generation<=0;receipt_tag<=0;
      ctl.commit<=0;ctl.barrier<=0;ctl.phase_mode<=0;ctl.winner<=255;ctl.pivot<=0;ctl.posted<=0;
    end else if(cfg.clear_epoch)begin
      first_error<=0;first_qid<=0;epoch<=0;wall<=0;busy<=0;bound<=0;receipt_valid<=0;ctl.serial<=0;
      ctl.commit<=0;ctl.barrier<=0;ctl.phase_mode<=0;ctl.winner<=255;ctl.pivot<=0;ctl.posted<=0;
    end else begin
      wall<=wall+1;
      if(first_error==0)begin
        first_qid<=cfg.queue_id;
        if(manager_error)first_error<={4'h1,detail};
        else if(fb[0].error)begin first_error<=fb[0].error_code;first_qid<=fb[0].error_qid;end
        else if(fb[1].error)begin first_error<=fb[1].error_code;first_qid<=fb[1].error_qid;end
        else if(valid&&!kind&&(!profile_ok||cfg.count==0))first_error<=8'h11;
        else if(load.pv&&epoch!=0&&epoch!=load.gen)first_error<=8'h21;
        else if(incoming&&cfg.gen>=epoch&&(mask_bad||cfg.gen!=epoch))first_error<=8'h20;
        else if((cfg.bind_route||cfg.bind_barrier)&&(cfg.gen!=epoch||mask_bad||!cfg.load_mode||
          (cfg.bind_barrier&&ctl.barrier)||(cfg.bind_route&&(cfg.producer>=24||bound[cfg.producer]))))
          first_error<=8'h22;
        else if(cfg.receipt_error)first_error<=8'h26;
        else if(|invalid)first_error<=8'h25;
        else if(|(capture&complete_failed))first_error<=8'h23;
        else if(ctl.commit&&!both_consume)first_error<=8'h24;
      end
      if(load.pv&&epoch==0)epoch<=load.gen;
      if(cfg.bind_route&&cfg.producer<24)begin
        bound[cfg.producer]<=1;signal_num[cfg.producer]<=cfg.signal_num;
      end
      ctl.posted<=capture&~complete_failed&~invalid;
      for(int i=0;i<24;i++)if(capture[i])ctl.serial[i]<=published[i]+1;
      if(cfg.bind_barrier)ctl.barrier<=1;
      // SYNC and NOTIFY stay at head. One registered grant releases all
      // participants at the next physical edge. Every winner advances RR.
      ctl.winner<=255;
      if(ctl.winner!=255)ctl.pivot<=ctl.winner==227?0:ctl.winner+1;
      else if(cfg.run&&!fault&&ctl.barrier&&arrived&&(fb[0].nominee_valid||fb[1].nominee_valid))
        ctl.winner<=selected;
      ctl.commit<=0;
      if(receipt_valid&&receipt_ready)receipt_valid<=0;
      if(ctl.offer)begin
        busy<=1;ctl.phase_mode<=phase_mode;
        receipt_tag<=cfg.tag;receipt_generation<=epoch;
      end else if(busy)begin
        if(!ctl.phase_mode&&both_consume)busy<=0;
        else if(ctl.commit)begin
          busy<=0;
          if(both_consume)begin receipt_valid<=1;receipt_cycle<=wall;end
        end else if(ctl.phase_mode&&both_match&&cfg.run&&!fault)ctl.commit<=1;
      end
    end
  end
endmodule
