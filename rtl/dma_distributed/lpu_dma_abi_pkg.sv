package lpu_dma_abi_pkg;
  // Descriptor ABI shared by I/D/P. M remains a relay fixture geometry
  // selector only; product I/D counts are not programmable.
  parameter bit ENABLE_SOC_ARM_CTRL = 0;
  parameter int MIU_MAX_BURST_BEATS = 32;
  localparam int BEAT_BYTES = 32;
  function automatic int ni(int m); return m==4?2:4; endfunction
  function automatic int reasm_per_hem(int m); return ni(m)/2; endfunction
  typedef struct packed { logic [63:0] addr; logic [7:0] len; } rd_req_t;
  typedef struct packed { logic [255:0] data; logic [1:0] resp; logic last; } rd_rsp_t;
  typedef struct packed { logic [63:0] addr; logic [7:0] id,len; logic [2:0] size;
                          logic [1:0] burst; } ax_t;
  typedef struct packed { logic [255:0] data; logic [7:0] id; logic [1:0] resp; logic last; } r_t;
  typedef struct packed { logic [255:0] data; logic [31:0] strb; logic last; } w_t;
  typedef struct packed { logic [7:0] id; logic [1:0] resp; } b_t;
  typedef struct packed {logic av,wv,br,rv,rr;logic [15:0] wa,ra;
                         logic [31:0] data;logic [3:0] strb;} lite_in_t;
  typedef struct packed {logic ar,wr,bv,rar,rv;logic [1:0] b,r;logic [31:0] data;} lite_out_t;
  typedef struct packed {logic arready,rvalid,awready,wready,bvalid;r_t r;b_t b;} mc_in_t;
  typedef struct packed {logic arvalid,rready,awvalid,wvalid,bready;ax_t ar,aw;w_t w;} mc_out_t;
  // Little-endian DDR ABI: common header first, opcode in byte zero.
  // Event fields: bit 7 enables, bits 5:0 select one of 64 event bits.
  typedef struct packed {
    logic [255:0] ext;
    logic [42:0] reserved;
    logic [7:0] mask_idx,lease,signal_id,dep_id;
    logic [31:0] stride; logic [63:0] addr; logic [31:0] count;
    logic [15:0] row_step,row; logic [4:0] stream; logic [6:0] bank;
    logic hem; logic [7:0] opcode;
  } d_desc_t;
  typedef enum logic [7:0] {DIRECT_LOAD,DIRECT_STORE,INDEXED_LOAD,
                            BG_WEIGHT_LOAD,EXPERT_LOAD} d_op_t;
  typedef struct packed {
    logic [87:0] reserved; logic [7:0] signal_id,dep_id;
    logic [15:0] words; logic [16:0] base; logic [31:0] bytes;
    logic [63:0] addr; logic [7:0] queue_id; logic [3:0] kind;
    logic fmt128,hem,slot; logic [7:0] opcode;
  } i_desc_t;
  typedef struct packed {logic [227:0] mask;logic [63:0] gen;logic [31:0] tag;
    logic bind_route,bind_barrier,receipt_ready,receipt_error;
    logic packet_write,packet_release;
    logic [7:0] packet_qid;
    logic [4:0] packet_index;
    logic [95:0] packet_header,packet_native;
    logic [31:0] packet_token;
    logic [4:0] producer;
    logic [5:0] signal_num;
    logic event_v,load_mode,run,clear_epoch,pv,lv;logic [7:0] queue_id;
    logic [8:0] base_idx,word_addr;logic [4:0] count;logic [95:0] word_data;} qout_t;
  typedef struct packed {logic [227:0] active;logic er,pr,lr,receipt,primed,done,fault,route_idle;
    logic [63:0] generation,edge_stamp;logic [31:0] tag;} qin_t;
  typedef enum logic [7:0] {LOAD_IMEM=0,WAIT_EVENT=3,SIGNAL_EVENT=4,END_PROGRAM=5} i_op_t;
  typedef struct packed {
    logic [159:0] reserved; logic [7:0] signal_id,dep_id;logic [31:0] count;
    logic [2:0] lane;logic [4:0] stream;logic [15:0] row;
    logic [6:0] bank;logic hem;logic [7:0] remote_node,opcode;
  } p_desc_t;
  typedef enum logic [7:0] {PEER_SEND,PEER_RECV,PEER_BARRIER} p_op_t;
  function automatic int burst_beats(logic [63:0] addr,logic [31:0] remaining,
                                     int max_beats=MIU_MAX_BURST_BEATS);
    int room,n;
    room=(4096-int'(addr[11:0]))/BEAT_BYTES;
    n=(remaining>max_beats)?max_beats:int'(remaining);
    return n<room?n:room;
  endfunction
endpackage
