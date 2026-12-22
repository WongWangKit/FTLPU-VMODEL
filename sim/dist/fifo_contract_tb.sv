// Check the queue contract relied on by descriptor tickets and two-beat payloads.
module fifo_contract_tb;
  bit clk,reset_n,push,pop;
  logic [512:0] data;
  wire [2:0] ready,valid;
  wire [512:0] front[3];
  wire [3:0] level[3];
  logic [512:0] refdata[3][8];
  int n[3];
  always #5 clk=!clk;
  for(genvar g=0;g<3;g++)begin: depth
    localparam int D=g==0?1:g==1?3:8;
    wire [$clog2(D+1)-1:0] occupancy;
    assign level[g]=4'(occupancy);
    lpu_fifo #(.DEPTH(D),.DATA_WIDTH(513)) dut(
      .clk_i(clk),.rst_ni(reset_n),.enqueue_valid_i(push),.enqueue_ready_o(ready[g]),
      .enqueue_data_i(data),.dequeue_valid_o(valid[g]),.dequeue_ready_i(pop),
      .dequeue_data_o(front[g]),.level_o(occupancy));
  end
  initial begin
    for(int i=0;i<160;i++)begin
      @(negedge clk);
      reset_n=i!=0 && i!=76;
      push=(i%40<30);
      pop=(i%40>=12);
      data={i[0],{16{i}}};
      #1;
      for(int g=0;g<3;g++)begin
        int d;
        d=g==0?1:g==1?3:8;
        if(!reset_n)n[g]=0;
        if(level[g]!==4'(n[g]) || valid[g]!==(n[g]!=0) ||
           ready[g]!==((n[g]<d)||pop) || (n[g]>0 && front[g]!==refdata[g][0]))
          $fatal(1,"queue mismatch step=%0d depth=%0d count=%0d",i,d,n[g]);
        if(reset_n)begin
          if(pop && n[g]>0)begin
            n[g]--;
            for(int k=0;k<n[g];k++)refdata[g][k]=refdata[g][k+1];
          end
          if(push && n[g]<d)begin refdata[g][n[g]]=data;n[g]++;end
        end
      end
    end
    $display("PASS FIFO depth=1,3,8 width=513 steps=160");
    $finish;
  end
endmodule
