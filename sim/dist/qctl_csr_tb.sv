module qctl_csr_tb import lpu_dma_abi_pkg::*;
();
  logic clk_i=0,rst_ni=0,running=0,quiescent=1,write_en=0;
  logic [15:0] wa,ra;
  logic [31:0] wd;wire [31:0] rd;
  wire wbad,rbad;
  logic [63:0] events=0;
  wire [63:0] release_event;
  qout_t q;qin_t fb;
  always #1 clk_i=~clk_i;
  lpu_qctl_config_csr csr(.clk_i,.rst_ni,.running,.quiescent,.enabled(1'b1),.write_en,.wa,.ra,.wd,
    .wbad,.rbad,.rd,.events,.release_event,.q,.fb);
  task automatic put(int address,data,bit reject=0);
    @(negedge clk_i);wa=address;wd=data;write_en=1;
    @(posedge clk_i);
    if(wbad!==reject)$fatal(1,"address=%h data=%h reject=%d",wa,wd,wbad);
    @(negedge clk_i);write_en=0;
  endtask
  initial begin
    fb='0;fb.route_idle=1;fb.pr=1;fb.active=1;fb.primed=1;fb.er=1;
    repeat(3)@(negedge clk_i);rst_ni=1;
    put('h4168,1);put('h4120,19);put('h4150,1<<17);put('h4164,1);
    put('h4100,1);put('h4128,35);put('h4170,'h1718,1);put('h4170,'h1704);
    if(!(q.bind_route&&q.producer==4&&q.signal_num==23&&q.tag==35))$fatal(1,"bad binding");
    put('h4174,1);if(!q.bind_barrier||q.bind_route)$fatal(1,"barrier config");
    put('h4168,0);running=1;put('h4168,4,1);put('h4168,1,1);
    put('h412c,'h00002417);events[23]=1;
    repeat(3)@(negedge clk_i);
    fb.receipt=1;fb.tag=35;fb.generation=19;fb.edge_stamp=123;
    @(posedge clk_i);if(!q.receipt_ready||release_event!==64'd1<<36)$fatal(1,"no receipt");
    @(negedge clk_i);if(|release_event)$fatal(1,"duplicated notification");
    ra='h4144;@(negedge clk_i);
    if(q.receipt_ready||!q.receipt_error)$fatal(1,"replayed receipt accepted");
    fb.receipt=0;
    if(rd!==123)$fatal(1,"bad stamp");
    running=0;quiescent=0;put('h4168,4,1);quiescent=1;
    fb.fault=1;put('h4168,4);fb.fault=0;
    put('h4168,1);put('h4120,19);put('h4164,1);put('h4168,0);
    fb.route_idle=0;put('h4168,4,1);fb.route_idle=1;
    put('h412c,'h80002500);repeat(2)@(negedge clk_i);
    fb.receipt=1;fb.generation=18;
    @(negedge clk_i);if(|release_event||q.receipt_ready||!q.receipt_error)$fatal(1,"stale receipt");
    fb.generation=19;@(negedge clk_i);if(q.receipt_ready|| |release_event)$fatal(1,"failed item revived");
    fb.receipt=0;fb.fault=1;
    put('h4168,4);
    if(!q.clear_epoch||q.event_v||q.run||q.pv||q.lv)$fatal(1,"fault recovery");
    $display("PASS QCTL CSR bindings, serial receipt, stale, duplicate, in-flight lock and fault clear");$finish;
  end
  initial begin #1000;$fatal(1,"timeout");end
endmodule
