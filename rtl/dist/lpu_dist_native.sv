// Local physical clock. Neither queue CE nor AXI ready can stretch an issued wave.
module lpu_dist_native import lpu_dist_pkg::*; #(
  parameter int T=4,F=52,localparam int N=2*F,S=36
)(
  input logic clk_i,rst_ni,
  input native_req_t [19:0] req_i,output native_rsp_t [19:0] rsp_o,
  input window_t window_i,input logic window_valid_i,output logic window_ready_o,
  input logic phase_start_i,input logic [63:0] generation_i,input logic [31:0] phase_i,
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
  window_t win[20][2];
  logic [19:0][1:0] armed,occupied;
  logic [19:0] want,launch,sel;
  logic [N-1:0] busy;
  logic [N-1:0][4:0] owner,rr;
  logic [19:0][S-1:0] live;
  logic [19:0][5:0] tail;
  typedef struct packed {
    logic slot,ctx,bad;
    logic [5:0] age;
    logic [6:0] bank;
    logic [14:0] row;
    logic [T*64-1:0] data;
  } flight_t;
  flight_t pipe_q[20][S];
  logic [19:0][1:0] ret,err;
  logic [19:0][T*64-1:0] gathered;
  wire [4:0] dst=(window_i.store?5'd10:5'd0)+window_i.endpoint;
  // Per-direction identities do not roll over while a generation is live.
  // The all-zero interval with zero quota is a targeted revoke, not a new grant.
  logic [19:0] have_id;
  logic [19:0][127:0] latest;
  wire [127:0] identity={window_i.gen,window_i.phase_id,window_i.seq};
  wire revoke=window_i.first==0 && window_i.limit==0 && window_i.quota==0;
  wire malformed=window_i.endpoint>=10||window_i.bank>=N||
    (!revoke && (window_i.quota==0 || window_i.first>=window_i.limit ||
      (locked && identity[127:32]<{epoch,phase_q}) ||
      (have_id[dst] && identity<=latest[dst])));
  wire cancel_fire=window_valid_i && window_ready_o && revoke;
  assign idle_o=!(|live);
  assign window_ready_o=!phase_start_i && !fault_o &&
    (malformed || revoke || (!armed[dst][window_i.slot]&&!occupied[dst][window_i.slot]));
  always_comb begin
    occupied='0;owner='0;busy='0;
    cmd_v='0;cmd='0;west_v='0;west_d='0;
    for(int i=0;i<20;i++)begin
      logic [4:0] sr;
      sr=fixed_sr(i%10);
      for(int k=0;k<S;k++)if(live[i][k])begin
        int b,a;
        b=pipe_q[i][k].bank;a=pipe_q[i][k].age;
        occupied[i][pipe_q[i][k].slot]=1;
        busy[b]=1;owner[b]=5'(i);
        if(i<10 && a<T)begin
          west_v[a*32+sr]=1;
          west_d[(a*32+sr)*64+:64]=pipe_q[i][k].data[a*64+:64];
        end
        // Both commands traverse d stages. The read samples traverse d back.
        if(a==15-(b>>3))begin
          cmd_v[b]=1;
          cmd[b]={2'b00,pipe_q[i][k].row,6'b0,(i<10),sr,2'b0,(i<10)};
        end
      end
    end
  end
  always_comb begin
    want=0;sel=0;
    for(int i=0;i<20;i++)begin
      int d,last_use;
      d=15-int'(req_i[i].bank[6:3]);
      last_use=1+d+(i<10?0:d)+T;
      for(int s=1;s>=0;s--)begin
        if(armed[i][s] && !(cancel_fire && dst==i && window_i.slot==s) && locked && !fault_o && !phase_start_i &&
           win[i][s].gen==epoch && win[i][s].phase_id==phase_q &&
           win[i][s].bank==req_i[i].bank && win[i][s].quota!=0 &&
           now>=win[i][s].first && 33'(now)+33'(last_use)<33'(win[i][s].limit) &&
           req_i[i].valid && !live[i][tail[i]] &&
           (i<10 || !occupied[i][1-s] || win[i][1-s].bank==req_i[i].bank))begin
          want[i]=1;sel[i]=1'(s);
        end
      end
    end
  end
  // One grant per bank. A competitor stops renewal, never an in-flight wave.
  always_comb begin
    launch=0;
    for(int b=0;b<N;b++)begin
      logic found;
      found=0;
      for(int n=0;n<20;n++)begin
        int i;
        i=int'(rr[b])+n;if(i>=20)i-=20;
        if(!found && want[i] && req_i[i].bank==b)begin
          found=1;
          launch[i]=!reserved_i[b] && (!busy[b] || owner[b]==i);
        end
      end
    end
    for(int i=0;i<20;i++)
      rsp_o[i]='{ready:launch[i],ret:ret[i],err:err[i],data:256'(gathered[i])};
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      have_id<=0;latest<=0;locked<=0;now<=0;phase_q<=0;epoch<=0;rr<=0;released_o<=0;
      fault_o<=0;live<=0;tail<=0;ret<=0;err<=0;armed<=0;gathered<=0;
    end else begin
      released_o<=0;ret<=0;err<=0;
      if(phase_start_i)begin
        if(!idle_o || (locked && (generation_i<epoch ||
           (generation_i==epoch && phase_i<=phase_q))))fault_o<=1;
        else begin locked<=1;phase_q<=phase_i;epoch<=generation_i;now<=0;end
      end else if(locked && now!='1)now<=now+1'b1;
      if(window_valid_i&&window_ready_o)begin
        if(malformed)fault_o<=1;
        else if(revoke)begin
          if(!armed[dst][window_i.slot] ||
             win[dst][window_i.slot].gen!=window_i.gen ||
             win[dst][window_i.slot].phase_id!=window_i.phase_id ||
             win[dst][window_i.slot].seq!=window_i.seq ||
             win[dst][window_i.slot].bank!=window_i.bank)fault_o<=1;
          else win[dst][window_i.slot].quota<=0;
        end else begin
          have_id[dst]<=1;latest[dst]<=identity;
          win[dst][window_i.slot]<=window_i;armed[dst][window_i.slot]<=1;
        end
      end
      for(int i=0;i<20;i++)begin
        for(int s=0;s<2;s++)if(armed[i][s] && !occupied[i][s] &&
          (win[i][s].quota==0 || (locked &&
            {win[i][s].gen,win[i][s].phase_id,win[i][s].limit}<={epoch,phase_q,now})))begin
          armed[i][s]<=0;released_o[2*i+s]<=1;
        end
        if(launch[i])begin
          live[i][tail[i]]<=1;
          pipe_q[i][tail[i]]<='{sel[i],req_i[i].ctx,1'b0,6'b0,
                                req_i[i].bank,req_i[i].row,req_i[i].data[T*64-1:0]};
          tail[i]<=tail[i]==(i<10?20:S-1)?0:tail[i]+1'b1;
          rr[req_i[i].bank]<=i==19?0:5'(i+1);
          win[i][sel[i]].quota<=win[i][sel[i]].quota-1'b1;
        end
        for(int k=0;k<S;k++)if(live[i][k])begin
          int t,b,d,sr;
          logic bad;
          logic [T*64-1:0] value;
          b=pipe_q[i][k].bank;d=15-(b>>3);sr=fixed_sr(i%10);
          t=int'(pipe_q[i][k].age)-1-d-(i<10?0:d);
          value=pipe_q[i][k].data;bad=pipe_q[i][k].bad||collision||bank_fault[b];
          if(t>=0 && t<T)begin
            if(i<10)bad|=!committed[b*T+t];
            else begin
              bad|=!east_v[t*32+sr];
              value[t*64+:64]=east_d[(t*32+sr)*64+:64];
            end
          end
          pipe_q[i][k].bad<=bad;
          pipe_q[i][k].data<=value;
          pipe_q[i][k].age<=pipe_q[i][k].age+1'b1;
          if(t==T-1)begin
            ret[i][pipe_q[i][k].ctx]<=1;err[i][pipe_q[i][k].ctx]<=bad;
            if(i>=10)gathered[i]<=value;
            live[i][k]<=0;
            if(bad)fault_o<=1;
          end
        end
      end
    end
  initial if(!(T inside {2,4})||F>52)$fatal(1,"dist native geometry");
endmodule
