// Each Raw MEM bank owns its Native transport store. A release is a tagged
// vector notification, never a retirement. Only a real issue handshake can
// decrement the number of outstanding vectors in this packet.
module lpu_qctl_mem_transport import lpu_dma_abi_pkg::*; #(
  parameter int QID=0, ROWS=8192
)(
  input logic clk_i,rst_ni,input qout_t cfg,
  input logic request,input logic [31:0] ordinal,
  input logic issue_ready,issue_fault,
  output logic issue_valid,output logic [31:0] instruction,
  output logic reserved,retired,fault
);
  typedef struct packed {
    logic [15:0] last_vec,sync_tag,delay_cycles;
    logic signed [13:0] stride;
    logic [23:0] last_cycle;
    logic [31:0] inst;
  } packet_t;
  packet_t store[16],locked;
  logic [63:0] epoch,locked_epoch;
  logic [4:0] loaded,next_idx,locked_idx;
  logic [15:0] vec,delay_left;
  logic [23:0] reserve_left;
  logic signed [16:0] row;
  logic token,issued_all,receipt;
  wire [95:0] h=cfg.packet_header,n=cfg.packet_native;
  wire [31:0] inst=n[33:2];
  wire [3:0] slot=4'(next_idx-1);
  wire [3:0] wr_slot=4'(cfg.packet_index-1);
  wire addressed=cfg.packet_qid==QID;
  wire writing=cfg.packet_write&&addressed;
  wire releasing=cfg.packet_release&&addressed;
  // Runtime icu_program.cpp: two 96-bit words, Extended/subtype 6 then
  // Instruction. Validate the affine range before the first side effect.
  wire signed [31:0] final_row=$signed({17'b0,inst[29:15]})+
    $signed({1'b0,h[17:2]})*$signed(h[63:50]);
  wire good_pair=h[1:0]==3 && h[95:88]==8'h06 && n[1:0]==0 && n[95:34]==0 &&
    (inst[2:0]==lpu_pkg::MEM_READ || inst[2:0]==lpu_pkg::MEM_WRITE) &&
    (!inst[31] || inst[2:0]==lpu_pkg::MEM_WRITE) &&
    inst[29:15]<ROWS && final_row>=0 && final_row<ROWS && final_row<32768;
  wire mine=cfg.gen==locked_epoch && ordinal==32'(locked_idx);
  wire live=cfg.run&&request&&!fault&&!cfg.clear_epoch;
  wire good_token=reserved&&live&&mine&&!issued_all&&!token&&
    cfg.packet_index==locked_idx && cfg.packet_token=={vec,locked.sync_tag};
  assign issue_valid=reserved&&live&&mine&&token&&delay_left==0&&!releasing&&!writing;
  assign instruction={locked.inst[31:30],row[14:0],locked.inst[14:0]};
  wire fire=issue_valid&&issue_ready&&!issue_fault;
  wire last_issue=fire&&vec==locked.last_vec;
  // Receipt is held locally (also across a paused queue). It cannot be
  // reinterpreted by the next ordinal, another bank, or the next generation.
  assign retired=live&&receipt&&mine&&!releasing&&!writing;
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      loaded<=0;next_idx<=1;epoch<=0;reserved<=0;receipt<=0;fault<=0;
      token<=0;issued_all<=0;vec<=0;delay_left<=0;reserve_left<=0;
    end else if(cfg.clear_epoch)begin
      loaded<=0;next_idx<=1;epoch<=0;reserved<=0;receipt<=0;fault<=0;
      token<=0;issued_all<=0;vec<=0;delay_left<=0;reserve_left<=0;
    end else if(!fault)begin
      if(writing)begin
        if(!cfg.load_mode||cfg.run||loaded==16||cfg.packet_index!=loaded+1||
          cfg.gen==0||(loaded!=0&&cfg.gen!=epoch)||!good_pair)fault<=1;
        else begin
          store[wr_slot]<='{h[17:2],h[33:18],h[49:34],h[63:50],h[87:64],inst};
          epoch<=cfg.gen;loaded<=loaded+1;
        end
      end
      if(releasing&&!good_token)fault<=1;
      if(reserved||receipt)begin
        if(cfg.run&&(!request||!mine||(reserved&&issue_fault)))fault<=1;
        if(retired)begin receipt<=0;next_idx<=next_idx+1;end
        if(live&&mine&&reserved)begin
          if(reserve_left!=0)reserve_left<=reserve_left-1;
          if(good_token&&releasing)begin token<=1;delay_left<=locked.delay_cycles;end
          if(token&&delay_left!=0)delay_left<=delay_left-1;
          if(fire)begin
            token<=0;
            if(last_issue)issued_all<=1;
            else begin row<=row+17'($signed(locked.stride));vec<=vec+1;end
          end
          if((last_issue||issued_all)&&reserve_left==0&&!issue_fault)begin
            reserved<=0;receipt<=1;
          end
        end
      end else if(live)begin
        if(ordinal!=32'(next_idx)||next_idx>loaded||cfg.gen!=epoch)fault<=1;
        else begin
          locked<=store[slot];locked_idx<=next_idx;locked_epoch<=epoch;
          row<=$signed({2'b0,store[slot].inst[29:15]});vec<=0;
          reserved<=1;reserve_left<=store[slot].last_cycle;
          issued_all<=0;token<=0;
        end
      end
    end
  end
endmodule
