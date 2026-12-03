// Two independently loaded product instances and two private AXI memories.
// No procedural assignment to a payload or to either product's internal state.
`timescale 1ns/1ps
module peer_pair_system_tb #(parameter integer V=32,ROWS=8192);
  bit clk=0;always #5 clk=~clk;
  wire av,ar,bv,br;wire [8*V-1:0] ad,bd;
  bit arm=0,service=1;int mode,e=0;
  always @(negedge clk)e++;
  // Zero storage. In the service-stall cases permission is closed BEFORE
  // any offer and opened monotonically. It can never withdraw a stalled VALID.
  wire transfer=av && service && br;
  logic pending_credit=0;
  wire reverse_case=mode==56;
  wire quiet=!(reverse_case?b.pbusy:a.pbusy) && !av && !bv && !pending_credit;
  shared_dma_system_tb #(.V(V),.PRODUCT_ROWS(ROWS),.PRODUCT_COLUMNS(52),.PEER_TEST(1),
    .PEER_FULL(1),.PAGE_TEST(1),.BG_TEST(1),.PAIR_NODE(1)) a(
    .pair_clk_i(clk),.pair_valid_i(bv),.pair_data_i(bd),.pair_ready_o(ar),
    .pair_valid_o(av),.pair_data_o(ad),.pair_ready_i(br && service),.pair_quiet_i(quiet),.pair_arm_i(arm));
  shared_dma_system_tb #(.V(V),.PRODUCT_ROWS(ROWS),.PRODUCT_COLUMNS(52),.PEER_TEST(1),
    .PEER_FULL(1),.PAGE_TEST(1),.BG_TEST(1),.PAIR_NODE(1)) b(
    .pair_clk_i(clk),.pair_valid_i(av && service),.pair_data_i(ad),.pair_ready_o(br),
    .pair_valid_o(bv),.pair_data_o(bd),.pair_ready_i(ar),.pair_quiet_i(quiet),.pair_arm_i(arm));

  localparam T=V/8;
  int hs=0,credits=0,atx=0,brx=0,stalls=0,nostart=0,wcount=0,gcount=0,ai=0,bi=0;
  int first_offer=-1,ta=-1,tb=-1,tx=-1,credit=-1,rxret=-1,commit_edge[T],consumer_edge[T];
  bit [T-1:0] stored=0,read_req=0,readback=0;
  logic was_stalled=0;logic [8*V-1:0] held;
  function automatic logic [63:0] gold(int t);
    for(int j=0;j<8;j++)gold[8*j+:8]=8'(5+11*(8*t+j));
  endfunction
  `define A_WAVE a.dut.u_fu_subsystems.gen_hemisphere[0].u_mem_subsystem.u_mem_wave
  `define B_WAVE b.dut.u_fu_subsystems.gen_hemisphere[0].u_mem_subsystem.u_mem_wave
  for(genvar k=0;k<T;k++)begin:g_tile
    `define B_LEAF b.dut.u_fu_subsystems.gen_hemisphere[0].u_mem_subsystem.u_native_mem.u_mem.gen_group[0].u_group.gen_slice[0].u_slice.gen_bank[0].u_logical_bank.gen_leaf[k].u_leaf
    always @(posedge clk)if(a.rst_ni && b.rst_ni && !reverse_case)begin
      if(a.dut.ip_busy && `A_WAVE.east_valid[k*32+31])begin
        if(`A_WAVE.east_data[(k*32+31)*64+:64]!==gold(k))$fatal(1,"A E31 tile bytes");
        gcount++;$display("EV edge=%0d name=A_E31 tile=%0d data=%h",e,k,gold(k));
      end
      if(b.dut.ip_busy && `B_LEAF.cmd_valid_i)begin
        if(`B_LEAF.cmd_row_i!=4)$fatal(1,"other destination row");
        if(`B_LEAF.cmd_opcode_i==1)begin
          if(stored[k] || `B_LEAF.cmd_stream_idx_i!=19 || !`B_LEAF.stream_valid_i ||
             `B_LEAF.stream_data_i!==gold(k) || credits!=1)$fatal(1,"B commit");
          stored[k]=1;commit_edge[k]=e;
          $display("EV edge=%0d name=B_leaf_write tile=%0d data=%h",e,k,`B_LEAF.stream_data_i);
        end else if(`B_LEAF.cmd_opcode_i==0)begin
          if(read_req[k] || stored!='1 || rxret<0 || e<=rxret || `B_LEAF.cmd_stream_idx_i!=7)$fatal(1,"early read");
          consumer_edge[k]=e;read_req[k]=1;$display("EV edge=%0d name=B_consumer tile=%0d",e,k);
        end else $fatal(1,"unexpected opcode");
      end
    end
    always @(negedge clk)if(!reverse_case && b.dut.ip_busy && `B_LEAF.read_valid_o && `B_LEAF.read_stream_idx_o==7)begin
      if(readback[k] || `B_LEAF.read_data_o!==gold(k) || `B_LEAF.mem_array[4]!==gold(k))$fatal(1,"B leaf readback");
      readback[k]=1;
    end
    `undef B_LEAF
  end
  always @(posedge clk)if(a.rst_ni && b.rst_ni && !reverse_case)begin
    if(e>1200 || a.fault || b.fault || a.isolate || b.isolate || bv ||
       a.pcmd || b.pcmd || a.pdone || b.pdone || a.dut.peer_program_rx_armed_o)
      $fatal(1,"pair fault/timeout e=%0d m=%0d a=%h b=%h",e,mode,a.dut.program_fault_code_o,b.dut.program_fault_code_o);
    if(a.pgack)begin ta=e;$display("EV edge=%0d name=A_START",e);end
    if(b.pgack)begin tb=e;$display("EV edge=%0d name=B_START",e);end
    if(a.dut.u_peer_subsystem.g_peer.u_program.load_i && a.dut.u_peer_subsystem.g_peer.u_program.control_i==0)begin
      ai++;$display("IMEM A q=%0d pc=%0d word=%h",a.dut.u_peer_subsystem.g_peer.u_program.queue_i,a.dut.u_peer_subsystem.g_peer.u_program.address_i,a.dut.u_peer_subsystem.g_peer.u_program.word_i);
    end
    if(b.dut.u_peer_subsystem.g_peer.u_program.load_i && b.dut.u_peer_subsystem.g_peer.u_program.control_i==0)begin
      bi++;$display("IMEM B q=%0d pc=%0d word=%h",b.dut.u_peer_subsystem.g_peer.u_program.queue_i,b.dut.u_peer_subsystem.g_peer.u_program.address_i,b.dut.u_peer_subsystem.g_peer.u_program.word_i);
    end
    if(av && first_offer<0)begin first_offer=e;$display("EV edge=%0d name=A_offer",e);end
    if(was_stalled && (!av || ad!==held))$fatal(1,"A withdrew/changed stalled TX");
    was_stalled<=av && !transfer;if(av)held<=ad;
    if(av && !transfer)begin
      stalls++;if(tb<0)nostart++;
      $display("EV edge=%0d name=TX_wait service=%b B_ready=%b B_armed=%b",e,service,br,b.dut.peer_program_rx_armed_o);
    end
    if(transfer)begin
      if(pending_credit || hs || a.dut.peer_program_retired_o!==1 || b.dut.peer_rx_valid_i!==1)$fatal(1,"link transfer");
      for(int k=0;k<T;k++)if(ad[64*k+:64]!==gold(k) || b.dut.peer_rx_data_i[64*k+:64]!==gold(k))$fatal(1,"link bytes");
      pending_credit<=1;hs++;$display("EV edge=%0d name=link_transfer",e);
    end
    if(a.dut.peer_program_retired_o!=0)begin
      if(!transfer || {a.dut.peer_program_sr_o,a.dut.peer_program_lane_o}!=={5'd31,3'd5})$fatal(1,"TX retirement");
      atx++;tx=e;$display("EV edge=%0d name=A_TX_retire",e);
    end
    if(b.pcredit)begin
      if(!pending_credit || credits || e<=tx || brx)$fatal(1,"RX pop/credit");
      pending_credit<=0;credit=e;credits++;$display("EV edge=%0d name=B_RX_credit",e);
    end
    if(b.dut.ip_busy && |`B_WAVE.west_valid)begin
      if(wcount>=T || `B_WAVE.west_valid!==((T*32)'(1)<<(32*wcount+19)) ||
          `B_WAVE.west_data[(32*wcount+19)*64+:64]!==gold(wcount))$fatal(1,"W5/other stream/tile/data");
      $display("EV edge=%0d name=B_W19 tile=%0d mask=%h",e,wcount,`B_WAVE.west_valid);wcount++;
    end
    if(b.dut.peer_program_retired_o!=0)begin
      if(b.dut.peer_program_retired_o!==2 || {b.dut.peer_program_sr_o,b.dut.peer_program_lane_o}!=={5'd19,3'd5} ||
         stored!='1 || e<=commit_edge[T-1])$fatal(1,"RX retirement");
      rxret=e;brx++;$display("EV edge=%0d name=B_RX_retire",e);
    end
  end
  `undef A_WAVE
  `undef B_WAVE
  // Reverse the program roles on the same physical wires, not the instance names.
  int rev_words_a=0,rev_words_b=0,rev_w=0,rev_tx=0,rev_cr=0,rev_rx=0,rev_e=0;
  int rev_last=-1,rev_first=-1;bit [T-1:0] rev_writes=0,rev_reads=0;
  for(genvar k=0;k<T;k++)begin:g_rev
    `define ARX a.dut.u_fu_subsystems.gen_hemisphere[0].u_mem_subsystem.u_native_mem.u_mem.gen_group[0].u_group.gen_slice[0].u_slice.gen_bank[0].u_logical_bank.gen_leaf[k].u_leaf
    always @(posedge clk)if(reverse_case && a.dut.ip_busy && `ARX.cmd_valid_i)begin
      if(`ARX.cmd_row_i!=4)$fatal;
      if(`ARX.cmd_opcode_i==1)begin
        if(rev_writes[k] || !`ARX.stream_valid_i || `ARX.cmd_stream_idx_i!=19 || `ARX.stream_data_i!==gold(k))$fatal(1,"reverse leaf");
        rev_writes[k]=1;if(k==T-1)rev_last=e;$display("EV edge=%0d name=A_leaf_write tile=%0d",e,k);
      end else if(`ARX.cmd_opcode_i==0)begin
        if(rev_rx!=1 || rev_writes!='1 || `ARX.cmd_stream_idx_i!=7)$fatal(1,"reverse consumer");if(k==0)rev_first=e;
        $display("EV edge=%0d name=A_consumer tile=%0d",e,k);
      end else $fatal;
    end
    always @(negedge clk)if(reverse_case && a.dut.ip_busy && `ARX.read_valid_o && `ARX.read_stream_idx_o==7)begin
      if(rev_reads[k] || `ARX.read_data_o!==gold(k))$fatal(1,"reverse readback");rev_reads[k]=1;
    end
    `undef ARX
  end
  always @(posedge clk)if(reverse_case && a.rst_ni && b.rst_ni)begin
    if(e>1200 || a.fault || b.fault || av || a.pcmd || b.pcmd)$fatal(1,"reverse timeout/fault");
    if(a.dut.u_peer_subsystem.g_peer.u_program.load_i && a.dut.u_peer_subsystem.g_peer.u_program.control_i==0)begin
      rev_words_a++;$display("IMEM A q=%0d pc=%0d word=%h",a.dut.u_peer_subsystem.g_peer.u_program.queue_i,a.dut.u_peer_subsystem.g_peer.u_program.address_i,a.dut.u_peer_subsystem.g_peer.u_program.word_i);
    end
    if(b.dut.u_peer_subsystem.g_peer.u_program.load_i && b.dut.u_peer_subsystem.g_peer.u_program.control_i==0)begin
      rev_words_b++;$display("IMEM B q=%0d pc=%0d word=%h",b.dut.u_peer_subsystem.g_peer.u_program.queue_i,b.dut.u_peer_subsystem.g_peer.u_program.address_i,b.dut.u_peer_subsystem.g_peer.u_program.word_i);
    end
    if(b.dut.ip_busy)for(int k=0;k<T;k++)if(b.dut.u_fu_subsystems.gen_hemisphere[0].u_mem_subsystem.u_mem_wave.east_valid[32*k+31])
      rev_e++;
    if(b.dut.peer_program_retired_o[0] !== (bv && ar))$fatal(1,"reverse handshake");
    if(bv && ar)begin
      if(pending_credit || {b.dut.peer_program_sr_o,b.dut.peer_program_lane_o}!=={5'd31,3'd5})$fatal;
      for(int k=0;k<T;k++)if(bd[64*k+:64]!==gold(k))$fatal;
      pending_credit<=1;rev_tx++;$display("EV edge=%0d name=B_TX_retire",e);
    end
    if(a.pcredit)begin if(!pending_credit)$fatal;pending_credit<=0;rev_cr++;$display("EV edge=%0d name=A_RX_credit",e);end
    if(a.dut.ip_busy && |a.dut.u_fu_subsystems.gen_hemisphere[0].u_mem_subsystem.u_mem_wave.west_valid)begin
      if(a.dut.u_fu_subsystems.gen_hemisphere[0].u_mem_subsystem.u_mem_wave.west_valid!==((T*32)'(1)<<(32*rev_w+19)))$fatal;
      rev_w++;
    end
    if(a.dut.peer_program_retired_o!=0)begin
      if(a.dut.peer_program_retired_o!==2 || {a.dut.peer_program_sr_o,a.dut.peer_program_lane_o}!=={5'd19,3'd5} || rev_writes!='1 || rev_last>=e)$fatal;
      rev_rx++;$display("EV edge=%0d name=A_RX_retire",e);
    end
  end
  task automatic arm_b;
    if(!a.progready || !b.progready || !quiet || a.pbusy || b.pbusy)$fatal(1,"arm without pair boundary");
    arm=1;@(negedge clk);arm=0;if(!b.dut.peer_program_rx_armed_o)$fatal(1,"missing B token");
  endtask
  initial begin
    if(!$value$plusargs("CASE=%d",mode) || mode<50 || mode>56)$fatal;
    service=mode!=52 && mode!=53;
    wait(a.rst_ni && b.rst_ni);@(negedge clk);
    if(reverse_case)begin
      fork a.pair_prepare(0);b.pair_prepare(1);join
      a.pair_start();b.pair_start();while(!a.pgdone || !b.pgdone)@(negedge clk);
      a.pair_readback();
      if(rev_words_a!=5 || rev_words_b!=2 || rev_tx!=1 || rev_cr!=1 || rev_rx!=1 ||
        rev_w!=T || rev_e!=T || rev_reads!='1 || rev_first<=rev_last || b.nw || a.nw!=1 || !quiet)$fatal(1,"reverse conservation");
      $display("T5 PASS V=%0d case=56 B_to_A last=%0d consumer=%0d",V,rev_last,rev_first);$finish;
    end
    fork a.pair_prepare(1);b.pair_prepare(0);join
    if(ai!=2 || bi!=5 || !a.np || !b.np || a.nr!=1 || b.nr!=1)$fatal(1,"private loader/DMA");
    if(mode==51 || mode==53 || mode==55)arm_b();
    if(mode==55)begin // An authorization cannot survive a pre-START soft reload.
      b.reload=1;@(negedge clk);b.reload=0;while(!b.reloaded)@(negedge clk);
      @(negedge clk);if(b.dut.peer_program_rx_armed_o)$fatal(1,"stale arm");
      b.pair_prepare(0);
    end
    if(mode==50 || mode==52)begin b.pair_start();a.pair_start();end
    else begin
      a.pair_start();while(!av)@(negedge clk);repeat(12)@(negedge clk);
      if(mode==54 || mode==55)begin
        b.pgstart=1;arm=1;@(negedge clk);arm=0;
        repeat(24)begin @(negedge clk);if(b.pgack || br || hs || credits || |stored || quiet || b.dut.peer_program_rx_armed_o)$fatal(1,"unreserved word admitted");end
        $display("T5 GUARDED V=%0d case=%0d wait=%0d late_arm_rejected=1 hs=0",V,mode,stalls);$finish;
      end else b.pair_start();
    end
    if(!service)begin
      while(!av || !br)@(negedge clk);repeat(19)@(negedge clk);
      if(hs || credits || |stored)$fatal(1,"backpressure bypass");service=1;
    end
    while(!a.pgdone || !b.pgdone)@(negedge clk);
    if(hs!=1 || atx!=1 || credits!=1 || brx!=1 || wcount!=T || gcount!=T ||
       stored!='1 || read_req!='1 || readback!='1 || credit>=commit_edge[T-1] ||
       pending_credit || b.dut.peer_program_rx_armed_o || !quiet ||
       ((mode==51 || mode==53) && (nostart<12 || tb<=first_offer)) ||
       ((mode==52 || mode==53) && stalls<19))$fatal(1,"conservation/timing");
    for(int k=1;k<T;k++)if(commit_edge[k]!=commit_edge[k-1]+1 || consumer_edge[k]!=consumer_edge[k-1]+1)$fatal(1,"broken tile wave");
    b.pair_readback();if(a.nw || b.nw!=1)$fatal(1,"private STORE");
    $display("T5 PASS V=%0d case=%0d Astart=%0d Bstart=%0d offer=%0d stalls=%0d tx=%0d credit=%0d last=%0d rxret=%0d consumer=%0d privateProgramAR=%0d/%0d",
      V,mode,ta,tb,first_offer,stalls,tx,credit,commit_edge[T-1],rxret,consumer_edge[0],a.np,b.np);
    $finish;
  end
endmodule
