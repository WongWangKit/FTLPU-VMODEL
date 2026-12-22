// Two in-order Load producers share one physical reorder RAM. A transaction
// ID names a return cursor only, never an RX slot or a Native completion.
module lpu_dma_axi_read import lpu_dma_abi_pkg::*, lpu_dma_topology_pkg::*; #(
  parameter int T=4, O_R=24, localparam int V=8*T
)(
  input logic clk_i,rst_ni,offer,input d_desc_t d,
  input logic [63:0] cycle_no,input logic [1:0] abort_page,input logic stop,
  output logic ready,done,error,quarantine,output logic [1:0] active,
  output logic [1:0][6:0] banks,
  output logic av,rr,output ax_t a,input logic ar,rv,input r_t r,
  output native_req_t req,input native_rsp_t rsp,output logic [31:0] issue_fault
);
  typedef struct packed {
    logic ctx,meta,upper;
    logic [6:0] dest,nvec;
    logic [5:0] left;
  } cursor_t;
  cursor_t ids[O_R],held;
  logic [O_R-1:0] live;
  logic [1:0] poison,idx;
  logic [1:0][63:0] addr;
  logic [1:0][31:0] left;
  logic [1:0][14:0] row;
  logic [1:0][7:0] slots;
  logic [1:0][5:0] debt;
  d_desc_t saved[2];
  logic head,tail,index_pending;
  logic [7:0] reserved,stored;
  logic [6:0] wp,rp;
  logic [127:0] filled;
  typedef struct packed {logic ctx,upper,pair;logic [255:0] data;} beat_t;
  beat_t ram[128],front;
  logic prefetched,second;
  assign ready=!active[tail]&&!stop&&!quarantine;
  wire push=offer&&ready;
  wire af=av&&ar;
  assign rr=1;
  wire rf=rv&&rr;
  wire known=r.id<O_R && live[r.id];
  cursor_t cur;
  assign cur=known?ids[r.id]:'0;
  wire malformed=rf&&(!known||r.last!=(cur.left==1)||(!cur.meta&&filled[cur.dest]));
  wire write_rx=rf&&!malformed&&!cur.meta;
  wire [31:0] index_word=r.data[saved[cur.ctx].ext[4:2]*32+:32];
  wire idx_bad=cur.meta && index_word>=saved[cur.ctx].ext[95:64];
  logic [1:0] fail;
  for(genvar k=0;k<2;k++)begin:g_ctx
    // The descriptor calendar is an additional permission, not a substitute
    // for a Native grant. Include the entrance register and final tile.
    wire [64:0] last_use=65'(cycle_no)+65'(16+T)-65'(saved[k].bank[6:3]);
    wire expired=saved[k].opcode==BG_WEIGHT_LOAD &&
      (abort_page[saved[k].lease[0]] ||
       (left[k]!=0||slots[k]!=0) && last_use>=65'(saved[k].ext[255:192]));
    assign banks[k]=saved[k].bank;
    assign fail[k]=poison[k]||stop||quarantine||expired;
  end
  assign done=active[head]&&(left[head]==0||fail[head])&&slots[head]==0&&debt[head]==0&&
              !(index_pending&&idx[head])&&!(av&&held.ctx==head)&&!quarantine;
  assign error=fail[head];
  // Registered AR replacement: the cursor already excludes the held packet.
  // Allocate space before asserting VALID, and hold the selected ID until fire.
  logic found,select_ctx,prepare;
  logic [7:0] chosen;
  logic [6:0] vectors,beats;
  logic [63:0] next_addr;
  logic meta,upper;
  always_comb begin
    int n,room;
    found=0;chosen=0;
    for(int i=O_R-1;i>=0;i--)if(!live[i]&&(!av||a.id!=i))begin
      chosen=8'(i);found=1;
    end
    select_ctx=(left[head]!=0&&!fail[head])?head:!head;
    meta=idx[select_ctx];
    next_addr=(meta?saved[select_ctx].ext[63:0]:addr[select_ctx])&~64'd31;
    upper=T==2&&addr[select_ctx][4];
    room=(4096-int'(next_addr[11:0]))/32;
    if(room>32)room=32;
    n=room*(32/V)-int'(upper);
    if(saved[select_ctx].stride!=V||meta)n=1;
    if(left[select_ctx]<n)n=int'(left[select_ctx]);
    vectors=7'(n);beats=meta?1:7'((n+int'(upper)+32/V-1)/(32/V));
    prepare=(!av||af)&&found&&active[select_ctx]&&!fail[select_ctx]&&n>0&&
      !malformed&&!(rf&&cur.ctx==select_ctx&&(r.resp!=0||idx_bad))&&
      !(rsp.ret[select_ctx]&&rsp.err[select_ctx])&&
      (meta?!index_pending:({1'b0,reserved}+beats<=128));
  end
  wire c=front.ctx;
  wire eligible=saved[c].opcode!=BG_WEIGHT_LOAD || cycle_no>=saved[c].ext[191:128];
  assign req.valid=prefetched&&!fail[c]&&eligible;
  assign req.ctx=c;
  assign req.row=row[c];
  assign req.bank=saved[c].bank;
  if(T==4)assign req.data=front.data;
  else assign req.data={128'b0,(second||front.upper)?front.data[255:128]:front.data[127:0]};
  wire launch=req.valid&&rsp.ready;
  // One-shot source code plus actual RID/ctx and bank when attributable.
  always_comb begin
    issue_fault=0;
    if(malformed)issue_fault={8'h81,r.id,16'd0};
    else if(rf&&(r.resp!=0||idx_bad))
      issue_fault={idx_bad?8'h83:8'h82,r.id,6'd0,r.resp,cur.ctx,banks[cur.ctx]};
    else for(int k=1;k>=0;k--)begin
      if(rsp.ret[k]&&(debt[k]==0||rsp.err[k]))issue_fault={8'h84,16'd0,1'(k),banks[k]};
      else if(active[k]&&fail[k]&&!poison[k]&&!stop&&!quarantine)
        issue_fault={8'h85,16'd0,1'(k),banks[k]};
    end
  end
  wire pop=prefetched&&(fail[c]||(launch&&(!front.pair||second)));
  wire [6:0] fetch=rp+7'(pop);
  // No same-address RAM read on write. filled[] rises on the write edge.
  always_ff @(posedge clk_i)begin
    if(write_rx)ram[cur.dest]<='{cur.ctx,cur.upper,T==2&&!cur.upper&&cur.nvec>=2,r.data};
    if((!prefetched||pop)&&filled[fetch])front<=ram[fetch];
  end
  always_ff @(posedge clk_i or negedge rst_ni)begin
    if(!rst_ni)begin
      head<=0;tail<=0;active<=0;poison<=0;idx<=0;index_pending<=0;left<=0;
      quarantine<=0;av<=0;a<='0;live<=0;held<='0;
      wp<=0;rp<=0;filled<=0;prefetched<=0;second<=0;stored<=0;reserved<=0;
      slots<=0;debt<=0;
    end else begin
      if(malformed)quarantine<=1;
      if(done)begin active[head]<=0;head<=!head;end
      if(push)begin
        active[tail]<=1;tail<=!tail;saved[tail]<=d;poison[tail]<=0;
        addr[tail]<=d.addr;left[tail]<=d.count;row[tail]<=d.row[14:0];idx[tail]<=d.opcode==INDEXED_LOAD;
      end
      if(af)begin
        av<=0;live[a.id]<=1;ids[a.id]<=held;
      end
      if(prepare)begin
        av<=1;a<='{addr:next_addr,id:chosen,len:8'(beats-1'b1),size:5,burst:1};
        held<='{select_ctx,meta,upper,wp,vectors,beats[5:0]};
        if(meta)index_pending<=1;
        else begin
          wp<=wp+beats;
          addr[select_ctx]<=addr[select_ctx]+64'(vectors)*saved[select_ctx].stride;
          left[select_ctx]<=left[select_ctx]-vectors;
        end
      end
      if(rf&&!malformed)begin
        if(r.resp!=0||idx_bad)poison[cur.ctx]<=1;
        if(r.last)live[r.id]<=0;
        else begin
          ids[r.id].dest<=cur.dest+1'b1;ids[r.id].left<=cur.left-1'b1;
          ids[r.id].nvec<=cur.nvec-(T==2&&!cur.upper?2:1);ids[r.id].upper<=0;
        end
        if(cur.meta)begin
          addr[cur.ctx]<=addr[cur.ctx]+(64'(index_word)<<9);idx[cur.ctx]<=0;index_pending<=0;
        end
      end
      if(!prefetched||pop)prefetched<=filled[fetch];
      if(write_rx)filled[cur.dest]<=1;
      if(launch)begin row[c]<=row[c]+saved[c].row_step[14:0];second<=1;end
      if(pop)begin filled[rp]<=0;rp<=rp+1'b1;second<=0;end
      reserved<=reserved+(prepare&&!meta?8'(beats):0)-8'(pop);
      stored<=stored+8'(write_rx)-8'(pop);
      for(int k=0;k<2;k++)begin
        slots[k]<=slots[k]+(prepare&&!meta&&select_ctx==k?8'(beats):0)-8'(pop&&c==k);
        debt[k]<=debt[k]+6'(launch&&c==k)-6'(rsp.ret[k]);
        if(active[k]&&(fail[k]||(rsp.ret[k]&&rsp.err[k])))poison[k]<=1;
        if(rsp.ret[k]&&debt[k]==0)quarantine<=1;
      end
    end
  end
  initial if(!(O_R inside {24,32,48})||!(T inside {2,4}))$fatal(1,"D read profile");
`ifndef SYNTHESIS
  always @(posedge clk_i)if(rst_ni&&!quarantine)begin
    assert(stored<=reserved && reserved<=128 && stored==$countones(filled));
    assert(slots[0]+slots[1]==reserved && $countones(live)+int'(av)<=O_R);
    if(af)assert(!live[a.id]&&int'(a.addr[11:0])+32*(int'(a.len)+1)<=4096);
  end
`endif
endmodule
