package lpu_dist_d_checks;
  import lpu_miu_cfg_pkg::*,lpu_dist_pkg::*;
  function automatic logic legal_transfer(input d_desc_t d,input int port_no,v,f,rows);
    logic [65:0] last;
    logic [48:0] last_row;
    last=66'(d.addr)+66'(d.count-1'b1)*66'(d.stride)+v-1;
    last_row=49'(d.row)+49'(d.count-1'b1)*49'(d.row_step);
    if(d.opcode==INDEXED_LOAD)begin
      if(d.ext[1:0]!=0||d.ext[63:42]!=0||d.ext[95:64]==0||d.ext[95]||
         d.ext[255:96]!=0||d.stride!=v||d.count>512/v)return 0;
      last=last+(66'(d.ext[95:64]-1'b1)<<9);
    end
    return d.opcode<=BG_WEIGHT_LOAD&&d.hem==port_no/8&&d.stream==fixed_sr(port_no%8)&&
      d.bank<2*f&&d.count!=0&&d.count<=rows&&d.row_step!=0&&!d.row_step[15]&&
      last_row<rows&&last[65:64]==0&&d.addr%v==0&&
      (d.count==1||(d.stride!=0&&d.stride%v==0))&&
      d.reserved==0&&!d.dep_id[6]&&!d.signal_id[6];
  endfunction
endpackage

module lpu_dist_dport import lpu_miu_cfg_pkg::*,lpu_dist_pkg::*; #(
  parameter int T=4,F=52,ROWS=8192,PORT_NO=0,O_R=24,O_W=16
)(
  input logic clk_i,rst_ni,valid,bad,child,input d_desc_t d,
  input logic [7:0] segment,input logic [1:0] abort_page,input logic [63:0] cycle_no,
  output logic take,completed,failed,isolated,busy,
  output logic [7:0] signal_id,seg_done,output logic child_done,page_done,slot,
  output logic [2*F-1:0] occupied,output logic [31:0] first_fault,
  input mc_in_t axi_i,output mc_out_t axi_o,
  output native_req_t ld,st,input native_rsp_t ld_rsp,st_rsp
);
  import lpu_dist_d_checks::*;
  logic rav,rr,wav,wv,br;
  ax_t ra,wa;w_t w;
  logic lr,ldone,lerr,liso,sr,sdone,serr,siso,sa;
  logic [1:0] la;
  logic [1:0][6:0] lb;
  logic [6:0] sb;
  logic [31:0] read_fault,write_fault;
  logic [1:0] head,tail,store_ticket,load_ticket[2];
  logic lhp,ltp;
  logic [3:0] live,finished,errors,internal_op,weight,lease;
  logic [3:0][7:0] sig,sid;
  wire invalid=bad||!legal_transfer(d,PORT_NO,T*8,F,ROWS);
  wire store=d.opcode==DIRECT_STORE;
  assign isolated=liso||siso;
  assign busy=|live;
  assign take=valid&&!isolated&&!live[tail]&&(invalid||(store?sr:lr));
  assign completed=live[head]&&finished[head];
  assign failed=completed&&errors[head];
  assign signal_id=sig[head];
  assign child_done=completed&&internal_op[head];
  assign page_done=completed&&weight[head];
  assign slot=lease[head];
  assign seg_done=sid[head];
  assign axi_o='{rav,rr,wav,wv,br,ra,wa,w};
  always_comb begin
    occupied=0;
    for(int i=0;i<2;i++)if(la[i])occupied[lb[i]]=1;
    if(sa)occupied[sb]=1;
  end
  lpu_dist_dread #(.T(T),.O_R(O_R)) reads(
    .clk_i,.rst_ni,.offer(take&&!invalid&&!store),.d,.cycle_no,.abort_page,.stop(siso),
    .ready(lr),.done(ldone),.error(lerr),.quarantine(liso),.active(la),.banks(lb),
    .av(rav),.rr,.a(ra),.ar(axi_i.arready),.rv(axi_i.rvalid),.r(axi_i.r),.req(ld),.rsp(ld_rsp),
    .issue_fault(read_fault));
  lpu_dist_dwrite #(.T(T),.O_W(O_W)) writes(
    .clk_i,.rst_ni,.offer(take&&!invalid&&store),.d,.stop(liso),
    .ready(sr),.done(sdone),.error(serr),.quarantine(siso),.active(sa),.bank(sb),
    .av(wav),.wv,.br,.a(wa),.w,.ar(axi_i.awready),.wr(axi_i.wready),
    .bv(axi_i.bvalid),.b(axi_i.b),.req(st),.rsp(st_rsp),.issue_fault(write_fault));
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)first_fault<=0;
    else if(!first_fault[31])begin
      if(read_fault!=0)first_fault<=read_fault;
      else if(write_fault!=0)first_fault<=write_fault;
      else if(take&&invalid)first_fault<={8'ha0,d.opcode,8'd0,d.hem,d.bank};
    end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      head<=0;tail<=0;lhp<=0;ltp<=0;live<=0;finished<=0;errors<=0;
      sig<=0;internal_op<=0;weight<=0;lease<=0;sid<=0;
    end else begin
      if(take)begin
        live[tail]<=1;finished[tail]<=invalid;errors[tail]<=invalid;sig[tail]<=d.signal_id;
        internal_op[tail]<=child;weight[tail]<=d.opcode==BG_WEIGHT_LOAD&&!bad;
        lease[tail]<=d.lease[0];sid[tail]<=segment;tail<=tail+1'b1;
        if(!invalid)begin
          if(store)store_ticket<=tail;
          else begin load_ticket[ltp]<=tail;ltp<=!ltp;end
        end
      end
      if(ldone)begin
        finished[load_ticket[lhp]]<=1;errors[load_ticket[lhp]]<=lerr;lhp<=!lhp;
      end
      if(sdone)begin finished[store_ticket]<=1;errors[store_ticket]<=serr;end
      if(completed)begin live[head]<=0;head<=head+1'b1;end
    end
endmodule
