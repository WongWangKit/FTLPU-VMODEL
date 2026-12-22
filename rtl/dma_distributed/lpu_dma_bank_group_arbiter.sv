// A local eight-bank reservation station. One setup arbiter, not one data path:
// independent banks can accept eight commands and retire eight vectors per tick.
module lpu_dma_bank_group_arbiter import lpu_dma_topology_pkg::*; #(
  parameter int G=0, N=8
)(
  input logic clk_i,rst_ni,
  input logic [31:0] now_i,
  input logic [N-1:0] reserved_i,
  input logic [3:0] ctl_valid_i,input reservation_t [3:0] ctl_i,
  output wire [N-1:0] bank_busy_o,
  output logic [39:0] grant_o,renew_o,settled_o,pause_o,
  output logic [31:0] cutoff_o,
  input logic [19:0] arriving_i,
  input logic [19:0][14:0] row_i,
  input logic [19:0][2:0] target_i,
  input logic [19:0] slot_i,
  input logic [39:0] receipt_i,
  input logic [39:0] withdraw_i,
  output logic [N-1:0] cmd_v,
  output logic [N-1:0][31:0] cmd,
  output logic fault_o
);
  // A slot is an unforgeable half-local reference to K: it cannot be
  // overwritten until this station has returned settled_o. No ABA on reuse.
  logic [N-1:0][39:0] waiting;
  logic [31:0] latest[40];
  logic [N-1:0] owned,closing,contested,returned;
  logic [5:0] owner[N];
  logic [31:0] cutoff[N],deadline[N],goal[N],seen[N];
  logic [5:0] inflight[N];
  assign bank_busy_o=owned;
  logic [5:0] rr[N],pick;
  logic [2:0] bank_rr,chosen;
  logic found,late,invalid;
  wire [32:0] earliest={1'b0,now_i}+2;
  always_comb begin
    contested='0;found=0;pick=0;chosen=0;
    // A per-bank RR cursor survives grants to other banks. All masks are
    // resident in this Group; no endpoint is polled across Groups.
    for(int b=0;b<N;b++)contested[b]=|waiting[b];
    for(int k=0;k<N;k++)begin
      int b;
      b=int'(bank_rr)+k;if(b>=N)b-=N;
      if(!found && contested[b] && !owned[b] && !reserved_i[b])begin
        chosen=3'(b);found=1;
      end
    end
    pick=rr[chosen];
    for(int k=39;k>=0;k--)begin
      int j;
      j=int'(rr[chosen])+k;if(j>=40)j-=40;
      if(waiting[chosen][j])pick=6'(j);
    end
    late=latest[pick]<earliest || withdraw_i[pick];
  end
  // Tapped, registered command lanes, not remote endpoint request signals.
  // No arbiter on the command path; owner is stable until the final receipt.
  always_comb begin
    cmd_v=0;cmd=0;invalid=0;returned=0;
    for(int i=0;i<20;i++)if(arriving_i[i])begin
      logic [2:0] b;
      b=target_i[i];
      if(!owned[b] || owner[b]!={5'(i),slot_i[i]} || cmd_v[b])invalid=1;
      else begin
        cmd_v[b]=1;
        cmd[b]={2'b00,row_i[i],6'b0,(i<10),fixed_sr(i%10),2'b0,(i<10)};
      end
    end
    for(int b=0;b<N;b++)if(owned[b])returned[b]=receipt_i[owner[b]];
  end

  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      bank_rr<=0;for(int b=0;b<N;b++)rr[b]<=0;
      owned<=0;closing<=0;waiting<=0;
      grant_o<=0;renew_o<=0;settled_o<=0;pause_o<=0;fault_o<=0;cutoff_o<=0;
    end else begin
      grant_o<=0;renew_o<=0;settled_o<=0;pause_o<=0;
      if(invalid)fault_o<=1;
      // Expiry also works while a compute reservation is held forever.
      for(int j=0;j<40;j++)if(latest[j]<earliest || withdraw_i[j])
        for(int b=0;b<N;b++)if(waiting[b][j])begin
          waiting[b][j]<=0;settled_o[j]<=1;
        end
      for(int c=0;c<4;c++)if(ctl_valid_i[c])begin
        logic [2:0] b;
        logic [5:0] sid;
        sid=ctl_i[c].sid;b=ctl_i[c].bank[2:0];
        if(ctl_i[c].finish)begin
          if(!owned[b] || owner[b]!=sid || closing[b])fault_o<=1;
          else begin
            closing[b]<=1;
            goal[b]<=ctl_i[c].total;
          end
        end else begin
          latest[sid]<=ctl_i[c].latest;
          // Speculation on an empty bank never joins an existing contest.
          if(!ctl_i[c].demand && (owned[b] || contested[b]))settled_o[sid]<=1;
          else waiting[b][sid]<=1;
        end
      end
      if(found)begin
        logic [2:0] b;
        logic [31:0] until_tick;
        b=chosen;bank_rr<=b==N-1?0:b+1'b1;
        rr[b]<=pick==39?0:pick+1'b1;
        waiting[b][pick]<=0;
        if(late)settled_o[pick]<=1;
        else begin
          until_tick=lease_end(earliest[31:0],latest[pick]);
          grant_o[pick]<=1;cutoff_o<=until_tick;
          owner[b]<=pick;owned[b]<=1;closing[b]<=0;
          cutoff[b]<=until_tick;deadline[b]<=latest[pick];
          seen[b]<=0;inflight[b]<=0;
        end
      end
      for(int b=0;b<N;b++)if(owned[b])begin
        // A new local compute reservation suppresses subsequent launches;
        // committed waves must already be protected by the static schedule.
        pause_o[owner[b]]<=reserved_i[b];
        if(cmd_v[b])seen[b]<=seen[b]+1'b1;
        if(cmd_v[b]!=returned[b])begin
          if(returned[b] && inflight[b]==0)fault_o<=1;
          inflight[b]<=returned[b]?inflight[b]-1'b1:inflight[b]+1'b1;
        end
        // A pending competitor stops the *next* quantum, not this one.
        if(!closing[b] && !contested[b] && !reserved_i[b] &&
           {1'b0,now_i}+4==cutoff[b] && cutoff[b]<deadline[b])begin
          renew_o[owner[b]]<=1;
          cutoff[b]<=lease_end(cutoff[b]+1'b1,deadline[b]);
        end
        // The final count may arrive before even the first command does.
        if(closing[b])begin
          if(seen[b]>goal[b])fault_o<=1;
          if(seen[b]==goal[b] && inflight[b]==0)begin
            owned[b]<=0;closing[b]<=0;settled_o[owner[b]]<=1;
          end
        end
      end
    end
  initial if(G>12 || N<1 || N>8)$fatal(1,"bank group geometry");
endmodule
