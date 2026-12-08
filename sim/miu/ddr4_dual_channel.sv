// Cycle service model, not a JEDEC pin model. Each channel grants 8 x 32 B
// per 5 clocks, shared by reads AND writes. Idle grants expire each edge.
module ddr4_dual_channel import lpu_miu_cfg_pkg::*; #(parameter int M=6)(
  input bit clk,rst_n,input mc_out_t req[M],output mc_in_t rsp[M],
  input logic [M-1:0] inject_unknown,input logic poison,poison_b,input logic [63:0] poison_addr,
  output longint unsigned rbytes,wbytes
);
  byte unsigned mem[longint unsigned];
  function automatic logic [7:0] getb(longint unsigned a);
    return mem.exists(a)?mem[a]:8'h0;
  endfunction
  task automatic put(input longint unsigned a,input logic [7:0] v);mem[a]=v;endtask
  bit live[M][256],bdue[M][256],berror[M][256],aw_live[M]; ax_t rd[M][256],aw[M];
  int ridx[M][256],due[M][256],widx[M],bt[M][256],tick;
  bit [7:0] rr[M],br[M];bit bvalid[M],rvalid[M];r_t rreg[M];b_t breg[M];
  int next_id[M];bit do_w[M];
  always_comb begin
    int cap[2];int p,ch;logic [63:0] a;
    // Opposite phases distribute the fractional service over time.
    for(int h=0;h<2;h++)cap[h]=1+int'(((tick+2*h)%5) inside {1,3,4});
    for(int i=0;i<M;i++)begin next_id[i]=-1;do_w[i]=0;end
    for(int k=0;k<M;k++)begin
      p=(tick+k)%M;
      // Alternate class priority; at most one W and one R per port/edge.
      for(int pass=0;pass<2;pass++)begin
        if(((pass+tick)%2)==0)begin
          a=aw[p].addr+32*widx[p];ch=int'(a[8]);
          if(aw_live[p]&&req[p].wvalid&&cap[ch]>0)begin do_w[p]=1;cap[ch]--;end
        end else if(!rvalid[p]||req[p].rready)begin
          for(int j=0;j<256;j++)begin
            int id;id=(int'(rr[p])+j)&255;
            if(live[p][id]&&due[p][id]<=tick&&next_id[p]<0)begin
              a=rd[p][id].addr+32*ridx[p][id];ch=int'(a[8]);
              if(cap[ch]>0)begin next_id[p]=id;cap[ch]--;end
            end
          end
        end
      end
    end
    for(int i=0;i<M;i++)rsp[i]='{arready:rst_n,awready:rst_n&&!aw_live[i],wready:do_w[i],
      rvalid:rvalid[i],bvalid:bvalid[i],r:rreg[i],b:breg[i]};
  end
  task automatic check_ax(input ax_t a);
    if($isunknown(a)||a.size!=5||a.burst!=1||a.addr[4:0]!=0||
       int'(a.addr[11:0])+32*(int'(a.len)+1)>4096)$fatal(1,"illegal external burst %h",a);
  endtask
  always @(posedge clk)begin
    if(!rst_n)begin
      tick<=0;rbytes<=0;wbytes<=0;
      for(int p=0;p<M;p++)begin
        rr[p]<=0;br[p]<=0;aw_live[p]<=0;rvalid[p]<=0;bvalid[p]<=0;widx[p]<=0;
        for(int j=0;j<256;j++)begin live[p][j]<=0;bdue[p][j]<=0;end
      end
    end else begin
      int rb,wb;rb=0;wb=0;tick<=tick+1;
      for(int p=0;p<M;p++)begin
        if(req[p].arvalid&&rsp[p].arready)begin
          int j;j=int'(req[p].ar.id);check_ax(req[p].ar);
          if(live[p][j])$fatal(1,"reused live RID");
          live[p][j]<=1;rd[p][j]<=req[p].ar;ridx[p][j]<=0;
          due[p][j]<=tick+35+(int'(req[p].ar.addr[12:5])+j+p)%16-1;
        end
        if(rvalid[p]&&req[p].rready)begin rvalid[p]<=0;rb+=32;end
        if(inject_unknown[p])begin
          if(rvalid[p]&&!req[p].rready)$fatal(1,"cannot replace stalled beat");
          rreg[p]<='{data:'0,id:8'hff,resp:0,last:1};rvalid[p]<=1;
        end else if(next_id[p]>=0)begin
          int j;logic [63:0] a;logic [255:0] data;j=next_id[p];a=rd[p][j].addr+32*ridx[p][j];
          for(int n=0;n<32;n++)data[8*n+:8]=getb(a+n);
          rvalid[p]<=1;rreg[p]<='{data:data,id:8'(j),resp:2'((poison&&a==poison_addr)?2:0),
                                 last:ridx[p][j]==rd[p][j].len};
          if(ridx[p][j]==rd[p][j].len)live[p][j]<=0;
          ridx[p][j]<=ridx[p][j]+1;rr[p]<=8'(j+1);
        end
        if(req[p].awvalid&&rsp[p].awready)begin
          check_ax(req[p].aw);aw_live[p]<=1;aw[p]<=req[p].aw;widx[p]<=0;
        end
        if(req[p].wvalid&&rsp[p].wready)begin
          longint unsigned a;a=aw[p].addr+32*widx[p];
          if(req[p].w.last!=(widx[p]==aw[p].len))$fatal(1,"WLAST mismatch");
          for(int n=0;n<32;n++)if(req[p].w.strb[n])begin put(a+n,req[p].w.data[n*8+:8]);wb++;end
          widx[p]<=widx[p]+1;
          if(req[p].w.last)begin aw_live[p]<=0;bdue[p][aw[p].id]<=1;
            berror[p][aw[p].id]<=poison_b&&aw[p].addr<=poison_addr&&
              poison_addr-aw[p].addr<32*(int'(aw[p].len)+1);
            bt[p][aw[p].id]<=tick+25+(int'(aw[p].id)+p)%11-1;end
        end
        if(bvalid[p]&&req[p].bready)bvalid[p]<=0;
        if(!bvalid[p]||req[p].bready)begin
          bit found;found=0;
          for(int n=0;n<256;n++)begin
            int j;j=(int'(br[p])+n)&255;
            if(!found&&bdue[p][j]&&bt[p][j]<=tick)begin found=1;bvalid[p]<=1;
              breg[p]<='{id:8'(j),resp:berror[p][j]?2'b10:2'b00};bdue[p][j]<=0;br[p]<=8'(j+1);end
          end
        end
      end
      rbytes<=rbytes+rb;wbytes<=wbytes+wb;
    end
  end
endmodule
