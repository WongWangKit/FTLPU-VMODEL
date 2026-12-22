// Local physical clock. Neither queue CE nor AXI ready can stretch an issued wave.
module lpu_dma_native_transport import lpu_dma_topology_pkg::*; #(
  parameter int T=4,F=52,localparam int N=2*F,S=32+T,G=(N+7)/8
)(
  input logic clk_i,rst_ni,
  input native_req_t [19:0] req_i,output native_rsp_t [19:0] rsp_o,
  input window_t window_i,input logic window_valid_i,output logic window_ready_o,
  input logic phase_start_i,input logic [63:0] generation_i,input logic [31:0] phase_i,
  input logic phase_permit_i,output logic phase_ready_o,
  output wire [N-1:0] bank_busy_o,
  output logic idle_o,fault_o,output logic [39:0] released_o,
  input logic [N-1:0] reserved_i,bank_fault,
  input logic [N*T-1:0] committed,
  input logic [T*32-1:0] east_v,input logic [T*32*64-1:0] east_d,input logic collision,
  output logic [N-1:0] cmd_v,output logic [N-1:0][31:0] cmd,
  output logic [T*32-1:0] west_v,output logic [T*32*64-1:0] west_d
);
  logic [63:0] epoch;
  logic [31:0] phase_q,now;
  logic locked;
  window_t win[40];
  typedef enum logic [2:0] {FREE,ARMED,ASKED,LEASED,FINISH,FENCED} state_t;
  state_t state[40];
  logic [31:0] latest[40],total[40],cutoff[40];
  logic [5:0] debt[40];
  logic [39:0] probe,stop,offer,demand,request_ctl,old_work;
  logic [19:0] launch,sel;
  logic [19:0][1:0] ret,err;
  logic [19:0][T*64-1:0] gathered;
  logic [19:0][S-1:0] live,slots,ctxs;
  logic [19:0][14:0] rows[15];
  logic [19:0][6:0] banks[15];
  logic [39:0] receipt,receipt_q,bad,context_id;
  logic [39:0][T*64-1:0] result;
  logic [19:0][1:0][3:0] level;
  logic [19:0][1:0][15:0] errors;
  logic [G-1:0][39:0] grant,renew,settled,withdraw,pause_lane;
  logic [G-1:0][31:0] until_tick;
  logic [G-1:0] local_fault;
  logic [3:0][G-1:0] directed;
  reservation_t [3:0] packet;
  logic [3:0][5:0] pick;
  logic [3:0][3:0] rr;
  logic [3:0] send_ctl;
  function automatic int last_use(input logic [6:0] b,input logic store);
    return 1+T+(15-int'(b[6:3]))*(store?2:1);
  endfunction
  wire [4:0] dst=(window_i.store?5'd10:5'd0)+window_i.endpoint;
  wire [5:0] dest={dst,window_i.slot};
  logic [19:0] have_id;
  logic [19:0][127:0] newest;
  wire [127:0] identity={window_i.gen,window_i.phase_id,window_i.seq};
  wire revoke=window_i.first==0 && window_i.limit==0 && window_i.quota==0;
  wire malformed=window_i.endpoint>=10 || window_i.bank>=N ||
    (!revoke && (window_i.quota==0 || window_i.first>=window_i.limit ||
      (locked && identity[127:32]<{epoch,phase_q}) ||
      (have_id[dst] && identity<=newest[dst])));
  wire cancel_fire=window_valid_i && window_ready_o && revoke;
  assign idle_o=!(|live);
  assign window_ready_o=!phase_start_i && !fault_o &&
    (malformed || revoke || state[dest]==FREE);
  wire phase_clear=!(|old_work) && !(|released_o) && !(|ret) && !(|level) &&
                   !(|local_fault) && !fault_o;
  // Back-to-back config and start are legal: veto unregistered new debt.
  logic quiet_q;
  assign phase_ready_o=quiet_q && phase_clear;
//
  // Four independent slow-control injectors. At most 10 slots share an
  // injector; only a registered packet to the addressed Group is valid.
  // End fences use the same fair channel even when no new launches are legal.
  for(genvar c=0;c<4;c++)begin:g_ctl
    always_comb begin
      send_ctl[c]=0;pick[c]=6'(10*c);
      for(int k=9;k>=0;k--)begin
        int j;
        j=int'(rr[c])+k;if(j>=10)j-=10;
        if(request_ctl[10*c+j])begin
          send_ctl[c]=1;pick[c]=6'(10*c+j);
        end
      end
    end
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin directed[c]<=0;rr[c]<=0;end
      else begin
        directed[c]<=0;
        if(send_ctl[c])begin
          logic [5:0] j;
          j=pick[c];
          rr[c]<=j==10*c+9?0:4'(j+1-10*c);
          directed[c][win[j].bank[6:3]]<=1;
          packet[c]<='{state[j]==FINISH,demand[j],j,win[j].bank,latest[j],total[j]};
        end
      end
  end
  // Address chain and Group taps. Register at age d-1, giving a command
  // at t+1+d at the physical Bank, independent of reservation latency.
  for(genvar g=0;g<G;g++)begin:g_group
    localparam int D=15-g,M=(N-8*g<8)?N-8*g:8;
    logic [3:0] valid;
    logic [19:0] arriving,which;
    logic [19:0][14:0] row;
    logic [19:0][2:0] bank;
    for(genvar c=0;c<4;c++)assign valid[c]=directed[c][g];
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin arriving<=0;withdraw[g]<=0;end
      else begin
        for(int j=0;j<40;j++)
          withdraw[g][j]<=state[j]==ASKED && stop[j] && win[j].bank[6:3]==g;
        for(int i=0;i<20;i++)begin
          arriving[i]<=live[i][D-1] && banks[D-1][i][6:3]==g;
          if(live[i][D-1] && banks[D-1][i][6:3]==g)begin
            bank[i]<=banks[D-1][i][2:0];
            row[i]<=rows[D-1][i];which[i]<=slots[i][D-1];
          end
        end
      end
    lpu_dma_bank_group_arbiter #(.G(g),.N(M)) u_arbiter(
      .clk_i,.rst_ni,.now_i(now),.reserved_i(reserved_i[8*g+:M]),
      .bank_busy_o(bank_busy_o[8*g+:M]),.ctl_valid_i(valid),.ctl_i(packet),
      .grant_o(grant[g]),.renew_o(renew[g]),.settled_o(settled[g]),.pause_o(pause_lane[g]),
      .withdraw_i(withdraw[g]),.cutoff_o(until_tick[g]),.arriving_i(arriving),
      .row_i(row),.target_i(bank),.slot_i(which),.receipt_i(receipt_q),
      .cmd_v(cmd_v[8*g+:M]),.cmd(cmd[8*g+:M]),.fault_o(local_fault[g]));
  end
  //
  always_comb begin
    for(int j=0;j<40;j++)begin
      logic current;
      current=locked && {win[j].gen,win[j].phase_id}=={epoch,phase_q};
      old_work[j]=(state[j]!=FREE && (state[j]!=ARMED ||
                   (locked && {win[j].gen,win[j].phase_id}<={epoch,phase_q})));
      stop[j]=!win[j].quota || fault_o || (cancel_fire && dest==j) ||
              (locked && {win[j].gen,win[j].phase_id}<{epoch,phase_q}) ||
              (current && (now>latest[j] || win[j].first>latest[j] ||
                           win[j].limit<=last_use(win[j].bank,j>=20)));
      demand[j]=req_i[j/2].valid && req_i[j/2].bank==win[j].bank;
      request_ctl[j]=state[j]==FINISH ||
        (state[j]==ARMED && !phase_start_i && current && !stop[j] &&
         (probe[j] || demand[j]) && {1'b0,now}+4>=win[j].first);
      offer[j]=state[j]==LEASED && current && !phase_start_i && !stop[j] &&
          now>=win[j].first && now<=cutoff[j] && demand[j] && !pause_lane[win[j].bank[6:3]][j] &&
          (j<20 || debt[j^1]==0);
    end
    for(int i=0;i<20;i++)begin
      launch[i]=offer[2*i] || offer[2*i+1];
      sel[i]=offer[2*i+1] && (!offer[2*i] || win[2*i+1].seq<win[2*i].seq);
      rsp_o[i]='{ready:launch[i],ret:ret[i],err:err[i],data:256'(gathered[i])};
    end
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      quiet_q<=1;locked<=0;now<=0;phase_q<=0;epoch<=0;
      have_id<=0;newest<=0;released_o<=0;fault_o<=0;
      for(int j=0;j<40;j++)begin state[j]<=FREE;debt[j]<=0;end
    end else begin
      released_o<=0;quiet_q<=phase_clear;
      if((|local_fault) || (|bad) || (collision && !idle_o))fault_o<=1;
      if(locked && now!='1)now<=now+1'b1;
      if(phase_start_i)begin
        if(!phase_permit_i || !phase_ready_o || (locked && {generation_i,phase_i}<={epoch,phase_q}))
          fault_o<=1;
        else begin locked<=1;phase_q<=phase_i;epoch<=generation_i;now<=0;end
      end
      if(window_valid_i&&window_ready_o)begin
        if(malformed)fault_o<=1;
        else if(revoke)begin
          if(state[dest]==FREE || {win[dest].gen,win[dest].phase_id,win[dest].seq}!=identity ||
             win[dest].bank!=window_i.bank)fault_o<=1;
          else win[dest].quota<=0;
        end else begin
          int offset;
          offset=last_use(window_i.bank,window_i.store);
          have_id[dst]<=1;newest[dst]<=identity;
          win[dest]<=window_i;state[dest]<=ARMED;probe[dest]<=1;
          latest[dest]<=window_i.limit>offset?window_i.limit-1-offset:0;
        end
      end
      for(int j=0;j<40;j++)if(state[j]!=FREE)begin
        logic fire,tx;
        logic [3:0] g;
        g=win[j].bank[6:3];
        fire=launch[j/2] && sel[j/2]==j%2;
        tx=send_ctl[j/10] && pick[j/10]==j;
        if(fire!=receipt[j])debt[j]<=fire?debt[j]+1'b1:debt[j]-1'b1;
        if(fire)begin
          total[j]<=total[j]+1'b1;
          win[j].quota<=win[j].quota-1'b1;
        end
        case(state[j])
          ARMED:if(stop[j])begin state[j]<=FREE;released_o[j]<=1;end
                else if(tx)begin state[j]<=ASKED;probe[j]<=0;end
          ASKED:if(grant[g][j])begin
            cutoff[j]<=until_tick[g];total[j]<=0;
            state[j]<=stop[j]?FINISH:LEASED;
          end else if(settled[g][j])state[j]<=ARMED;
          LEASED:if(stop[j] || now>=cutoff[j] || (fire && win[j].quota==1))
            state[j]<=FINISH;
          // A purely speculative reservation cannot auto-renew forever.
          // An actual second-slot stream and a late first vector may renew.
          else if(renew[g][j] && (total[j]!=0 || demand[j] || debt[j^1]!=0))
            cutoff[j]<=lease_end(cutoff[j]+1'b1,latest[j]);
          FINISH:if(tx)state[j]<=FENCED;
          FENCED:if(settled[g][j])begin
            if(debt[j]!=0)fault_o<=1;
            state[j]<=ARMED;
          end
          default:fault_o<=1;
        endcase
      end
    end

  // Regenerate each slot's tile stream from its fixed flight distance. Only
  // the two local slot taps are read; no half-wide search for bank owners.
  for(genvar i=0;i<20;i++)begin:g_lane
    localparam int SR=fixed_sr(i%10),DEPTH=2+T+(i<10?15:30);
    if(i<10)begin:g_inject
      for(genvar t=0;t<T;t++)begin:g_tile
        logic [63:0] delay[t+1];
        always_ff @(posedge clk_i)begin
          delay[0]<=req_i[i].data[64*t+:64];
          for(int k=1;k<=t;k++)delay[k]<=delay[k-1];
        end
        assign west_v[32*t+SR]=live[i][t];
        assign west_d[(32*t+SR)*64+:64]=delay[t];
      end
    end
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)live[i]<=0;
      else begin
        live[i][DEPTH-1:0]<={live[i][DEPTH-2:0],launch[i]};
        slots[i]<={slots[i][S-2:0],sel[i]};
        ctxs[i]<={ctxs[i][S-2:0],req_i[i].ctx};
        if(launch[i])begin
          rows[0][i]<=req_i[i].row;banks[0][i]<=req_i[i].bank;
        end
        for(int k=1;k<15;k++)if(live[i][k-1])begin
          rows[k][i]<=rows[k-1][i];banks[k][i]<=banks[k-1][i];
        end
      end
    for(genvar s=0;s<2;s++)begin:g_slot
      localparam int J=2*i+s;
      logic [T-1:0] bad_d,bad_q;
      logic [T*64-1:0] tiles_d;
      always_comb begin
        int b,a;
        b=win[J].bank;a=last_use(win[J].bank,i>=10)-T;
        tiles_d='0;bad_d='0;receipt[J]=0;context_id[J]=0;
        if(debt[J]!=0)begin
          for(int t=0;t<T;t++)if(live[i][a+t] && slots[i][a+t]==s)begin
            bad_d[t]=collision || bank_fault[b] ||
                     (i<10?!committed[b*T+t]:!east_v[t*32+SR]);
            if(t>0)bad_d[t]|=bad_q[t-1];
            if(i>=10)tiles_d[t*64+:64]=east_d[(32*t+SR)*64+:64];
          end
          receipt[J]=live[i][a+T-1] && slots[i][a+T-1]==s;
          context_id[J]=ctxs[i][a+T-1];
        end
        bad[J]=bad_d[T-1];
      end
      // Align all T samples of one Store vector with its last tile.
      for(genvar t=0;t<T;t++)begin:g_align
        logic [63:0] shift[T-t];
        assign shift[0]=tiles_d[64*t+:64];
        for(genvar k=1;k<T-t;k++)
          always_ff @(posedge clk_i)shift[k]<=shift[k-1];
        assign result[J][64*t+:64]=shift[T-1-t];
      end
      always_ff @(posedge clk_i or negedge rst_ni)
        if(!rst_ni)begin receipt_q[J]<=0;bad_q<=0;end
        else begin receipt_q[J]<=receipt[J];bad_q<=bad_d;end
    end
    always_ff @(posedge clk_i or negedge rst_ni)
      if(!rst_ni)begin
        ret[i]<=0;err[i]<=0;gathered[i]<=0;level[i]<=0;errors[i]<=0;
      end else begin
        // A Load completion can bunch by at most 12 cycles (d=3..15).
        // Separate elastic error streams preserve even two returns to one ctx.
        for(int h=0;h<2;h++)begin
          logic [17:0] q;
          logic [4:0] n;
          n=level[i][h];q={2'b0,errors[i][h]};
          for(int s=0;s<2;s++)if(receipt[2*i+s] && context_id[2*i+s]==h)begin
            q[n]=bad[2*i+s];n=n+1'b1;
            if(i>=10)gathered[i]<=result[2*i+s];
          end
          ret[i][h]<=n!=0;err[i][h]<=n!=0 && q[0];
          level[i][h]<=n?4'(n-1):0;errors[i][h]<=q[16:1];
        end
      end
  end
  for(genvar sr=0;sr<32;sr++)if(sr<18 || (sr>19 && sr<24))begin:g_unwired
    for(genvar t=0;t<T;t++)begin
      assign west_v[t*32+sr]=0;assign west_d[(t*32+sr)*64+:64]=0;
    end
  end
  initial if(!(T inside {2,4})||F>52 || F==0)$fatal(1,"dist native geometry");
endmodule
