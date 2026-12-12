`timescale 1ns/1ps
// W3 retains its original image, numerical checks and two synchronous epochs.
// A second host activity uses the same CSR only during W3's first execution
// interval, when the original host is waiting for actual FU issue edges.
module bparallel_mixed_peer_tb import lpu_miu_cfg_pkg::*; #(parameter int M=6,T=4);
  miu_system_tb #(.M(M),.T(T),.ARM(0)) s(.link_v(1'b0),.link_r(1'b0),.link_d('0),
     .out_v(),.out_r(),.out_d(),.node_done());
  bit checked,observe;
  int weight_commits,weight_during_peer,peer_edges;
  always @(posedge s.clk) if(observe && s.dut.program_running_o) begin
    if(|(s.dut.weight_wave&s.dut.mreq&s.dut.mready))begin
      weight_commits++;
      if(s.received>0&&s.sent<3)weight_during_peer++;
    end
    if((s.peer_test&&s.peer_rxr&&s.received<3)||(s.peer_txv&&s.cycle%5!=0))peer_edges++;
  end
  initial begin
    p_desc_t d;logic [31:0] n,err;int start_cycle;
    // D-ring 0 first retires ordinary LOAD/STORE; global START alone is not
    // evidence that the subsequent background descriptor is active.
    do @(negedge s.clk);while(!(s.dut.program_running_o===1'b1 &&
      (|(s.dut.weight_wave&s.dut.mreq&s.dut.mready))===1'b1));
    if(s.testname!="W3")$fatal(1,"overlay requires +CASE=W3");
    start_cycle=s.cycle;observe=1;
    // Use west bank 13, a distinct stream and independent event IDs.
    d='0;d.opcode=PEER_RECV;d.hem=1;d.bank=13;d.row=71;d.stream=30;d.lane=3;d.count=3;d.signal_id='hb4;
    s.tcm[0][0]=d;d.opcode=PEER_SEND;d.dep_id='hb4;d.signal_id='hb5;s.tcm[1][0]=d;
    d='0;d.opcode=PEER_BARRIER;d.dep_id='hb5;d.signal_id='hb6;s.tcm[1][1]=d;
    s.peer_test=1;
    for(int h=0;h<2;h++)begin s.mmio('h3000+64*h,'h80000+4096*h);s.mmio('h3008+64*h,4);end
    s.mmio('h3050,2);s.mmio('h3010,1);
    do begin s.read_csr('h3054,n);
      if(s.cycle-start_cycle>1500||!s.dut.program_running_o)$fatal(1,"Peer did not retire during first execution interval");
    end while(n!=2);
    s.read_csr('h3058,err);
    if(err!==0||s.ev[54:52]!==3'b111||s.received!=3||s.sent!=3||s.credits!=3||s.tcm_read!=3||
       peer_edges!=6||weight_commits==0||weight_during_peer==0)$fatal(1,"concurrency or Peer framing: w=%0d p=%0d rx/tx=%0d/%0d",weight_commits,peer_edges,s.received,s.sent);
    observe=0;checked=1;
    $display("PEER_MIX_CHECKED real_FU_window=%0d cycles weight_commits=%0d during_peer=%0d peer_transfers=%0d",s.cycle-start_cycle,weight_commits,weight_during_peer,peer_edges);
  end
  // The runner must see the complete W3 scoreboard as well as this overlay.
  final if(!checked)$error("W3 finished without mixed Peer evidence");
endmodule
