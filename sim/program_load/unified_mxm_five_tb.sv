// Five independent packed singleton images; a paused PARAM queue must not stall the other four.
module unified_mxm_five_tb;
  bit clk=0, rst=0, wr=0, prime=0, run=0, body=0;
  always #5 clk=~clk;
  wire [4:0] ready,idle,fault,issue;
  logic [4:0] fired=0;
  integer beat=0;
  for(genvar q=0;q<5;q++)begin:g
    localparam int TARGET=q==0?1:q==1?7:q==2?2:q==3?3:8;
    // Absolute-start field, queue-specific operand field, singleton/run and compact markers.
    localparam int OP_OFFSET=q==3?43:q==4?47:38;
    localparam logic [48:0] COMMAND=q==0?2:q==1?1:q==2?1:q==3?8:4096;
    localparam logic [127:0] PAYLOAD=(128'd5<<3)|(128'(COMMAND)<<OP_OFFSET);
    wire local_run=run && (q!=1 || beat<5 || beat>=9);
    logic [31:0] cycle=0;wire [31:0] stamp;wire [48:0] inst;
    lpu_mxm_local_imem_frontend #(.TARGET_KIND(TARGET),.IMEM_DEPTH(16)) u(
      .clk_i(clk),.rst_ni(rst),.clear_i(1'b0),.program_reset_i(1'b0),
      .load_valid_i(wr),.load_address_i(17'(3+body)),.load_data_i(body?PAYLOAD:128'h15),.load_strb_i(4'hf),
      .load_last_i(body),.prime_valid_i(prime),.run_i(local_run),.schedule_cycle_i(cycle),.issue_ready_i(1'b1),
      .issue_valid_o(issue[q]),.issue_instruction_o(inst),.issue_cycle_o(stamp),
      .frontend_ready_o(ready[q]),.frontend_idle_o(idle[q]),.fault_o(fault[q]));
    always @(posedge clk)if(rst)begin
      if(local_run)cycle<=cycle+1;
      if(issue[q] !== (run && beat==(q==1?9:5)))$fatal(1,"issue queue=%0d wall=%0d local=%0d",q,beat,cycle);
      if(issue[q])begin
        if(fired[q] || stamp!==5 || cycle!==stamp || inst!==COMMAND)
          $fatal(1,"issue mismatch q=%0d expected=%h actual=%h",q,COMMAND,inst);
        fired[q]<=1;
      end
    end
  end
  always @(posedge clk)begin
    if(run)beat<=beat+1;
    if(rst && fault!==0)$fatal(1,"frontend fault %b",fault);
  end
  initial begin
    repeat(4)@(negedge clk);rst=1;wr=1;
    @(negedge clk);body=1;@(negedge clk);wr=0;prime=1;
    @(negedge clk);prime=0;wait(&ready);@(negedge clk);run=1;
    repeat(13)@(negedge clk);
    if(!(&fired) || !(&idle))$fatal(1,"queues did not retire %b idle=%b",fired,idle);
    $display("PASS five physical macro queues: four simultaneous issues, independent PARAM pause, five exact payloads");$finish;
  end
  initial begin #10000;$fatal(1,"five-queue timeout");end
endmodule
