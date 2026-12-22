// Optional WriteTap path of the real MEM/SRF integration (not enabled by lpu_top).
// Read every value twice: at the reverse-indexed Tap, then after forwarding to G0.
module dist_cells_tb #(parameter int T=4);
  localparam int N=12, R=48;
  bit clk,rst;
  logic [103:0] v;
  logic [103:0][31:0] inst;
  logic [T*32-1:0] wt;
  logic [T*32-1:0][63:0] data;
  wire [32*T-1:0] sample_v;
  wire [104*T-1:0] resp,internal_err,commit;
  wire [104*T-1:0][63:0] rd;
  wire [32*T-1:0] col_err,invalid;
  wire [32*T*32-1:0] cells_v;
  wire [32*T*32-1:0][63:0] cells_d;
  wire [14*64*T-1:0] consume;
  wire fault;
  lpu_mem_srf_integration #(.HAS_WRITETAP(1),.MEM_DEPTH_ROWS(32),.SUPERLANES(T)) dut(
    .clk_i(clk),.rst_ni(rst),.bank_issue_valid_i(v),.bank_issue_i(inst),
    .wt_valid_i(wt),.wt_data_i(data),.wt_target_i('0),.wt_sample_valid_o(sample_v),
    .fu_return_valid_i('0),.fu_return_data_i('0),.boundary_valid_i('0),.boundary_data_i('0),
    .state_valid_o(cells_v),.state_data_o(cells_d),.mem_boundary_consume_o(consume),
    .normal_write_committed_o(commit),.mem_producer_valid_o(resp),.mem_producer_data_o(rd),
    .mem_internal_collision_o(internal_err),.srf_collision_o(col_err),
    .srf_invalid_consume_o(invalid),.mem_fault_valid_o(fault));
  function automatic logic [63:0] value(input int j,w,t);
    return {16'hceda,8'(w),8'(t),32'(j+1)};
  endfunction
  function automatic bit active(input int j);
    return j>=0 && j<N;
  endfunction
  int reads,samples,checks;
  initial begin
    v=0;inst=0;wt=0;data=0;
    repeat(2)begin #2;clk=1;#2;clk=0;end
    rst=1;
    for(int c=0;c<100;c++)begin
      bit [32*T*32-1:0] live;
      bit [104*T-1:0] returned;
      bit [14*64*T-1:0] consumed;
      live=0;returned=0;consumed=0;
      v=0;inst=0;wt=0;
      for(int w=0;w<4;w++)begin
        int b,q,j;
        b=(12-w)*8;q=8*w;
        for(int t=0;t<T;t++)begin
          j=c-t*3;
          wt[t*32+q]=active(j);data[t*32+q]=value(j,w,t);
          if(active(j-1-w))samples++;
          if(active(j-14))consumed[(64+32+q)*T+t]=1;
        end
        // Long command: skew 3. W14 -> W(13-w) -> W1.
        j=c-2-w;
        if(active(j))begin v[b]=1;inst[b]=32'hc0000101|(q<<3)|(j<<15);end
        j=c-14;
        if(active(j))begin v[w]=1;inst[w]=32'h40000101|(q<<3)|(j<<15);end
        j=c-R;
        if(active(j))begin
          v[b]=1;inst[b]=32'h40000000|(q<<3)|(j<<15);
          v[w]=1;inst[w]=32'h40000000|((q+1)<<3)|(j<<15);
        end
      end
      #2;
      if(consume!==consumed)$fatal(1,"non-destructive Tap or downstream consume c=%d",c);
      clk=1;#1;
      if({fault,internal_err,col_err,invalid}!=='0)$fatal(1,"physical fault c=%d",c);
      for(int w=0;w<4;w++)for(int t=0;t<T;t++)begin
        int q,j,k;
        q=8*w;
        if(sample_v[q*T+t]!==active(c-3*t-1-w))$fatal(1,"Tap w=%d t=%d c=%d",w,t,c);
        for(int x=1;x<=14;x++)begin
          j=c-3*t-(14-x);k=((16+x)*T+t)*32+q;
          if(active(j))begin
            live[k]=1;checks++;
            if(cells_d[k]!==value(j,w,t))$fatal(1,"W payload c=%d column=%d",c,x);
          end
        end
        for(int i=0;i<2;i++)begin
          int g,b;
          g=i?0:12-w;b=i?w:g*8;
          j=c-R-3*t;
          if(active(j))begin
            returned[b*T+t]=1;reads++;
            if(rd[b*T+t]!==value(j,w,t))$fatal(1,"readback c=%d b=%d tile=%d",c,b,t);
          end
          for(int x=g+1;x<=15;x++)begin
            j=c-R-3*t-(x-g);k=(x*T+t)*32+q+i;
            if(active(j))begin
              live[k]=1;checks++;
              if(cells_d[k]!==value(j,w,t))$fatal(1,"E payload c=%d column=%d",c,x);
            end
          end
        end
      end
      if(resp!==returned || cells_v!==live)$fatal(1,"physical occupancy c=%d",c);
      clk=0;#1;
    end
    $display("PASS DIST_CELLS T=%d samples=%d reads=%d cells=%d",T,samples,reads,checks);$finish;
  end
endmodule
