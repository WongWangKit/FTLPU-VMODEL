package lpu_dma_topology_pkg;
  localparam int I_PORTS=4, D_PORTS=16, P_PORTS=4;
  localparam int ENDPOINTS=10, DIRECTIONS=2*ENDPOINTS;
  // Half-local endpoint: D0..D7, P0..P1. Reverse direction adds 10.
  function automatic logic [4:0] fixed_sr(input int p);
    case(p)
      0,1,2,3,4,5:return 5'(24+p);
      6,7:return 5'(12+p);
      8,9:return 5'(22+p);
      default:return 'x;
    endcase
  endfunction
  typedef struct packed {
    logic [63:0] gen;
    logic [31:0] phase_id,seq,first,limit,quota;
    logic [6:0] bank;
    logic [3:0] endpoint;
    logic store,slot;
  } window_t;
  typedef struct packed {
    logic valid,ctx;
    logic [6:0] bank;
    logic [14:0] row;
    logic [255:0] data;
  } native_req_t;
  typedef struct packed {
    logic ready;
    logic [1:0] ret,err;
    logic [255:0] data;
  } native_rsp_t;
  // Half-local slot references remain immutable until their return fence.
  typedef struct packed {
    logic finish,demand;
    logic [5:0] sid;
    logic [6:0] bank;
    logic [31:0] latest,total;
  } reservation_t;
  function automatic logic [31:0] lease_end(input logic [31:0] first,latest);
    return ({1'b0,first}+23>latest)?latest:first+23;
  endfunction
endpackage
