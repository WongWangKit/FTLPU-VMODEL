// A binding is immutable until all producers, pipeline stages and consumers
// are empty. FIFO positions encode ordered occurrences, not sticky tag levels.
// One static edge per input/output; multicast to computing queues is separate.
module lpu_dma_dependency_tracker(
  input logic clk_i,rst_ni,write_i,quiet_i,
  input logic [15:0] wa,ra,input logic [31:0] wd,
  output logic wbad,rbad,output logic [31:0] rd,
  input logic [23:0] take,complete,failed,
  input logic [23:0][7:0] dep,signal_num,retire_id,
  input logic [1:0] page_free,output wire [1:0] page_credit,input logic [63:0] compat,
  output logic [23:0] allow,reject,output logic [63:0] offered,
  output logic fault
);
  // Sources 0..23 retire in CQ order, 24 and 25 are PAGE_FREE pulses.
  logic [25:0] valid,post,post_error;
  logic [25:0][5:0] tag;
  logic [23:0] bound;
  logic [23:0][4:0] src;
  logic [23:0][5:0] expected;
  logic [25:0][4:0] reserved;
  logic [25:0][15:0] status;
  logic [25:0][3:0] wp,rp;
  logic [25:0][4:0] used;
  logic [25:0] pop,book;
  wire [4:0] from=wd[4:0],to=wa[6:2],read_idx=ra[6:2];
  wire clear=wa=='h4280 && wd==1;
  // The manager is the sole producer per slot. Its registered pulse is
  // already committed, even before it reaches the reservation counter.
  for(genvar k=0;k<2;k++)
    assign page_credit[k]=!valid[k+24] || reserved[k+24]+5'(page_free[k])<16;
  always_comb begin
    wbad=!quiet_i||(|reserved)||(|post);
    if(!clear)begin
      logic [4:0] n;
      wbad|=wa[7]||to>=24||from>=26||wd[31:14]!=0||wd[7:5]!=0||
            wd[13:8]>=62||bound[to]||valid[from];
      // Only the configuration port walks the proposed directed graph.
      n=from;
      for(int k=0;k<24;k++)begin
        if(n==to)wbad=1;
        if(n<24&&bound[n])n=src[n];else n=31;
      end
    end
    rbad=ra[7]||read_idx>=24;
    rd=0;
    if(!rbad && bound[read_idx])
      rd={1'b1,2'd0,reserved[src[read_idx]],3'b0,used[src[read_idx]],2'd0,
          expected[read_idx],3'b0,src[read_idx]};
  end
  always_comb begin
    offered=0;allow=0;reject=0;
    for(int j=0;j<24;j++)begin
      logic routing,wait_dep,credit;
      logic [4:0] n;
      n=src[j];routing=bound[j]&&dep[j][7]&&!dep[j][6];
      wait_dep=dep[j][7]&&!dep[j][6];
      credit=valid[j]&&signal_num[j]=={2'b10,tag[j]};
      if(routing)begin
        reject[j]=dep[j][5:0]!=expected[j]||(used[n]!=0&&status[n][rp[n]]);
        allow[j]=used[n]!=0||reject[j];
        if(used[n]!=0)offered[expected[j]]=1;
      end else allow[j]=!wait_dep||compat[dep[j][5:0]];
      if(credit&&reserved[j]==16)allow[j]=0;
    end
  end
  always_comb begin
    pop=0;book=0;
    for(int j=0;j<24;j++)begin
      if(bound[j])pop[src[j]]=take[j]&&dep[j]=={2'b10,expected[j]}&&used[src[j]]!=0;
      book[j]=take[j]&&valid[j]&&signal_num[j]=={2'b10,tag[j]};
    end
    book[25:24]=page_free&valid[25:24];
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      valid<=0;bound<=0;post<=0;post_error<=0;reserved<=0;used<=0;wp<=0;rp<=0;
      tag<=0;src<=0;expected<=0;fault<=0;
    end else begin
      if(write_i&&!wbad)begin
        if(clear)begin valid<=0;bound<=0;end
        else begin
          valid[from]<=1;tag[from]<=wd[13:8];
          bound[to]<=1;src[to]<=from;expected[to]<=wd[13:8];
        end
      end
      for(int i=0;i<26;i++)begin
        if(i<24)begin
          post[i]<=valid[i]&&complete[i]&&retire_id[i]=={2'b10,tag[i]};
          post_error[i]<=failed[i];
        end else begin post[i]<=book[i];post_error[i]<=0;end
        if(book[i]&&!pop[i]&&reserved[i]>=16)fault<=1;
        else reserved[i]<=reserved[i]+5'(book[i])-5'(pop[i]);
        if(post[i])begin
          if(used[i]>=reserved[i])fault<=1;
          status[i][wp[i]]<=post_error[i];wp[i]<=wp[i]+1'b1;
        end
        if(pop[i])rp[i]<=rp[i]+1'b1;
        used[i]<=used[i]+5'(post[i])-5'(pop[i]);
      end
    end
endmodule
