// Native read reservations count whole bus beats; at T=2 either one or two
// returned half-vectors complete a reservation. W consumption alone frees it.
module lpu_dma_axi_write import lpu_dma_abi_pkg::*, lpu_dma_topology_pkg::*; #(
  parameter int T=4,O_W=16,localparam int V=8*T
)(
  input logic clk_i,rst_ni,offer,stop,input d_desc_t d,
  output logic ready,done,error,quarantine,active,output logic [6:0] bank,
  output logic av,wv,br,output ax_t a,output w_t w,
  input logic ar,wr,bv,input b_t b,
  output native_req_t req,input native_rsp_t rsp,output logic [31:0] issue_fault
);
  d_desc_t saved;
  logic [31:0] request_left,reply_left,send_left;
  logic [63:0] issue_addr,reply_addr,send_addr;
  logic [14:0] row;
  logic [6:0] reserved,stored,debt;
  logic [5:0] wp,rp;
  logic paired,poison;
  logic [127:0] lower;
  logic [O_W-1:0] live,sent;
  logic [5:0] wleft;
  typedef struct packed {logic [255:0] data;logic [31:0] strb;} item_t;
  item_t ram[64],front,reply;
  logic front_valid;
  wire contiguous=T==2&&saved.stride==16;
  assign bank=saved.bank;
  assign ready=!active&&!quarantine&&!stop;
  assign error=poison||stop||quarantine;
  // The W beat already held in front is independent of the next Native request.
  // Reuse its TX credit on handshake; a returning full beat can also fill
  // the next registered burst without an extra packet-assembly cycle.
  wire af=av&&ar,wf=wv&&wr;
  assign req='{valid:active&&!error&&request_left!=0&&(reserved<64||paired||wf),
               ctx:1'b0,bank:bank,row:row,data:256'b0};
  wire launch=req.valid&&rsp.ready;
  wire reserve=launch&&!paired;
  wire ret=rsp.ret[0]&&debt!=0;
  wire enqueue=ret&&(!contiguous||reply_addr[4]||reply_left==1);
  always_comb begin
    if(T==4)reply='{rsp.data,32'hffff_ffff};
    else if(!reply_addr[4])reply='{{128'b0,rsp.data[127:0]},32'h0000_ffff};
    else if(contiguous&&reply_left<saved.count)reply='{{rsp.data[127:0],lower},32'hffff_ffff};
    else reply='{{rsp.data[127:0],128'b0},32'hffff_0000};
  end
  assign br=1;
  wire bf=bv&&br;
  wire bmatch=b.id<O_W&&live[b.id]&&sent[b.id];
  always_comb begin
    issue_fault=0;
    if(bf&&!bmatch)issue_fault={8'h91,b.id,16'd0};
    else if(bf&&b.resp!=0)issue_fault={8'h92,b.id,6'd0,b.resp,1'b0,bank};
    else if((rsp.ret[0]&&(debt==0||rsp.err[0]))||rsp.ret[1])issue_fault={8'h93,17'd0,bank};
  end
  wire packet_end=(av||wv)&&(!av||af)&&(!wv||(wf&&wleft==1));
  wire [5:0] peek=rp+6'(wf);
  wire [6:0] available=stored-7'(wf);
  assign w='{data:front.data,strb:front.strb,last:wleft==1};
  logic found,start;
  logic [7:0] free_id;
  logic [6:0] vectors;
  logic [5:0] beats;
  always_comb begin
    int room,n;
    // Count aligned bus beats, not full beats after the first valid byte.
    // At T=2 and offset 0xff0, one upper half still fits before the page.
    room=128-int'(send_addr[11:5]);
    if(room>32)room=32;
    n=room*(32/V)-int'(T==2&&send_addr[4]);
    if(saved.stride!=V)n=1;
    if(send_left<n)n=int'(send_left);
    vectors=7'(n);beats=6'((n+int'(T==2&&send_addr[4])+32/V-1)/(32/V));
    found=0;free_id=0;
    for(int i=O_W-1;i>=0;i--)if(!live[i])begin found=1;free_id=8'(i);end
    start=active&&!error&&found&&send_left!=0&&(available+7'(enqueue))>=beats&&
          ((!av&&!wv)||packet_end)&&!(bf&&(!bmatch||b.resp!=0))&&!(ret&&rsp.err[0]);
  end
  assign done=active&&!av&&!wv&&debt==0&&live==0&&!quarantine&&
              (error||(request_left==0&&reply_left==0&&send_left==0&&reserved==0));
  // Registered output with explicit same-slot bypass on an empty-to-nonempty
  // transition. No data is removed while AW or W stalls the next packet.
  always_ff @(posedge clk_i)begin
    if(enqueue)ram[wp]<=reply;
    if(!front_valid||wf)begin
      if(available!=0)front<=ram[peek];
      else if(enqueue)front<=reply;
    end
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      active<=0;poison<=0;quarantine<=0;av<=0;wv<=0;a<='0;live<=0;sent<=0;
      wp<=0;rp<=0;front_valid<=0;reserved<=0;stored<=0;debt<=0;paired<=0;
      wleft<=0;request_left<=0;reply_left<=0;send_left<=0;
    end else begin
      if(bf)begin
        if(!bmatch)quarantine<=1;
        else begin
          live[b.id]<=0;sent[b.id]<=0;if(b.resp!=0)poison<=1;
        end
      end
      if((rsp.ret[0]&&debt==0)||rsp.ret[1])quarantine<=1;
      if(offer&&ready)begin
        saved<=d;active<=1;poison<=0;request_left<=d.count;reply_left<=d.count;send_left<=d.count;
        row<=d.row[14:0];issue_addr<=d.addr;reply_addr<=d.addr;send_addr<=d.addr;
        wp<=0;rp<=0;front_valid<=0;reserved<=0;stored<=0;paired<=0;
      end else if(active)begin
        if(done)active<=0;
        if(stop)poison<=1;
        debt<=debt+7'(launch)-7'(ret);
        reserved<=reserved+7'(reserve)-7'(wf);
        stored<=available+7'(enqueue);
        front_valid<=available!=0||enqueue;
        if(launch)begin
          request_left<=request_left-1;row<=row+saved.row_step[14:0];
          issue_addr<=issue_addr+saved.stride;
          paired<=contiguous&&!issue_addr[4]&&request_left>1;
        end
        if(ret)begin
          if(rsp.err[0])poison<=1;
          lower<=rsp.data[127:0];reply_left<=reply_left-1;reply_addr<=reply_addr+saved.stride;
          if(enqueue)wp<=wp+1'b1;
        end
        if(af)av<=0;
        if(wf)begin
          rp<=rp+1'b1;wleft<=wleft-1'b1;if(wleft==1)wv<=0;
        end
        if(packet_end)sent[a.id]<=1;
        if(start)begin
          av<=1;wv<=1;wleft<=beats;live[free_id]<=1;
          a<='{addr:send_addr&~64'd31,id:free_id,len:8'(beats-1'b1),size:5,burst:1};
          send_addr<=send_addr+64'(vectors)*saved.stride;send_left<=send_left-vectors;
        end
        if(request_left==0&&debt==0&&!error&&send_left!=0&&
           !av&&!wv&&available<beats)poison<=1;
      end
    end
  initial if(!(O_W inside {8,16,32})||!(T inside {2,4}))$fatal(1,"D write profile");
`ifndef SYNTHESIS
  always @(posedge clk_i)if(rst_ni&&!quarantine)begin
    assert(stored<=reserved && reserved<=64);
    if(wv)assert(front_valid&&stored!=0&&wleft!=0);
    if(af)assert(int'(a.addr[11:0])+32*(int'(a.len)+1)<=4096);
  end
`endif
endmodule
