module qctl_transport_tb import lpu_dma_abi_pkg::*;();
  logic clk_i=0,rst_ni=0,request=0,issue_ready=1;
  logic [31:0] ordinal=1;
  qout_t cfg;
  wire issue_valid,reserved,retired,fault;
  wire [31:0] instruction;
  always #1 clk_i=~clk_i;
  lpu_qctl_mem_transport #(.QID(104),.ROWS(1024)) dut(
    .clk_i,.rst_ni,.cfg,.request,.ordinal,.issue_ready,.issue_fault(1'b0),
    .issue_valid,.instruction,.reserved,.retired,.fault);
  int issues,receipts;
  always @(posedge clk_i)begin
    if(issue_valid&&issue_ready)begin
      if(!reserved||instruction!==((29-issues*3)<<15|24<<3))$fatal(1,"wrong packet issue");
      issues++;$display("TRACE issue=%d at=%t row=%0d",issues,$time,instruction[29:15]);
    end
    if(retired)begin
      if(reserved||issues!=2||receipts!=0)$fatal(1,"early/duplicate retirement");
      receipts++;$display("TRACE protocol retirement at=%t",$time);
    end
  end
  task automatic load_packet(bit bad_header=0);
    request=0;ordinal=1;cfg='0;cfg.clear_epoch=1;@(negedge clk_i);cfg.clear_epoch=0;
    cfg.load_mode=1;cfg.gen=17;cfg.packet_qid=104;cfg.packet_index=1;
    cfg.packet_header={8'h06,24'd20,14'h3ffd,16'd2,16'h1234,16'd1,2'b11};
    cfg.packet_header[95]=bad_header;
    cfg.packet_native=96'((29<<15|24<<3)<<2);
    cfg.packet_write=1;@(negedge clk_i);cfg.packet_write=0;cfg.load_mode=0;
    cfg.run=1;request=1;@(negedge clk_i);
  endtask
  task automatic notify(int idx);
    cfg.packet_token={idx[15:0],16'h1234};cfg.packet_release=1;
    @(negedge clk_i);cfg.packet_release=0;
  endtask
  initial begin
    cfg='0;repeat(3)@(negedge clk_i);rst_ni=1;
    load_packet(1);if(!fault||reserved)$fatal(1,"bad header");
    load_packet();cfg.packet_qid=105;notify(0);
    repeat(4)@(negedge clk_i);if(fault||issues||receipts)$fatal(1,"foreign notification");
    cfg.packet_qid=104;cfg.packet_index=2;notify(0);if(!fault||receipts)$fatal(1,"wrong ordinal");
    load_packet();cfg.gen=16;notify(0);if(!fault||receipts)$fatal(1,"old generation");
    load_packet();notify(1);if(!fault||receipts)$fatal(1,"early token");
    load_packet();notify(0);notify(0);if(!fault||issues||receipts)$fatal(1,"duplicate token");
    load_packet();issue_ready=0;notify(0);repeat(2)@(negedge clk_i);
    if(!issue_valid)$fatal(1,"delay");
    repeat(3)@(negedge clk_i);if(!issue_valid||issues||receipts)$fatal(1,"lost reservation");
    issue_ready=1;@(negedge clk_i);notify(1);repeat(4)@(negedge clk_i);
    if(issues!=2||receipts||!reserved)$fatal(1,"short reservation");
    wait(retired);@(negedge clk_i);@(negedge clk_i);request=0;
    if(fault||receipts!=1||issues!=2)$fatal(1,"retire");
    notify(1);if(!fault||receipts!=1)$fatal(1,"late duplicate");
    $display("PASS native synchronized packet header/stride/token/credit/retirement");$finish;
  end
  initial begin #1000;$fatal(1,"timeout");end
endmodule
