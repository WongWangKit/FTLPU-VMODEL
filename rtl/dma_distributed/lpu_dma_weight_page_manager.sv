// The runtime installs a directory (first,count), then sorted 8-word
// segments. Validation happens once on the final word of each segment.
// No DDR is read and no page is allocated during plan validation.
module lpu_dma_weight_page_manager import lpu_dma_abi_pkg::*,lpu_dma_topology_pkg::*,lpu_dma_transfer_checks_pkg::*; #(
  parameter int T=4,F=52,ROWS=8192,parameter bit ARM=0,
  localparam int B=4*F,V=T*8
)(
  input logic clk_i,rst_ni,enabled,wr,
  input logic [15:0] wa,ra,input logic [31:0] wd,
  output logic wbad,rbad,output logic [31:0] rd,
  input logic [B-1:0] inflight,external_claim,occupied,reader_mask,reader_enter,
  input logic reader_fault,output logic [1:0] page_free,input logic [1:0] page_credit,output wire page_watch,
  output logic [B-1:0] protect,readable,
  input logic [15:0] valid,bad,engine_busy,accepted,page_done,child_done,port_err,slot,
  input logic [15:0][7:0] seg_done,input d_desc_t desc[16],
  output logic [1:0] abort_page,output logic [63:0] cycle_no,
  output logic [15:0] offer,invalid,child,hold,taken,done,failed,
  output logic [7:0] segment_id,signal_id,output d_desc_t command[16]
);
  logic [1:0][223:0] masks;
  logic [1:0][B-1:0] held;
  logic [1:0] leased,resident,tainted,cache_valid;
  logic [1:0][63:0] page,version;
  logic [63:0] staged_gen,staged_page,epoch,img,efirst,elimit;
  logic [1:0][10:0] cache_id;
  logic [10:0] nexpert;
  logic [8:0] nsegment;
  logic [8:0] first[1024],length[1024];
  logic [8:0] next_segment,entry;
  logic [10:0] directory,current;
  logic field_hi,sealed_plan;
  logic [2:0] field;
  logic [31:0] raw[7];
  logic [7:0] prev_bank;
  logic [16:0] prev_end;
  logic [31:0] streams[1024];
  logic [B-1:0] banks[1024];
  typedef struct packed {
    logic [63:0] addr;
    logic [15:0] count;
    logic hem;
    logic [6:0] bank;
    logic [14:0] row;
    logic [4:0] stream;
    logic [3:0] port_no;
  } plan_t;
  plan_t plan[256],part;
  wire [6:0] bank={raw[4][5:0],raw[5][0]};
  wire [7:0] dest={raw[3][0],bank};
  wire [32:0] endrow=33'(raw[6])+raw[2];
  wire [64:0] last_addr=65'({raw[1],raw[0]})+65'(raw[2])*V-1;
  wire [9:0] curr=current[9:0];
  wire first_in_entry=entry==first[curr];
  wire last_in_entry=entry+1'b1==first[curr]+length[curr];
  wire [3:0] service={raw[3][0],(wd>=24?3'(wd-24):3'(wd-12))};
  wire good=raw[0]%V==0&&!last_addr[64]&&raw[2]!=0&&raw[3]<2&&raw[4]<F&&raw[5]<2&&
    endrow<=ROWS&&wd==fixed_sr(service[2:0])&&
    (first_in_entry||dest>prev_bank||(dest==prev_bank&&raw[6]>=prev_end));
  typedef enum logic [1:0] {IDLE,ISSUE,DRAIN,REPORT} state_t;
  state_t state;
  d_desc_t job,choice,segment;
  logic [3:0] owner,selected,rr;
  logic [8:0] issued,total;
  logic [255:0] pending,returned;
  logic [1:0] page_error;
  logic found,legal,hit,expert,job_err;
  logic [B-1:0] allowed;
  logic [9:0] expert_no;
  logic [15:0] requested;
  wire lock_cfg=state!=IDLE||(|leased)||(|engine_busy)||(|inflight)||(|external_claim)||(|reader_mask)||(|reader_enter);
  wire [B-1:0] readers=occupied|external_claim|inflight|reader_enter;
  logic [1:0] watch,seen;
  assign page_watch=|watch;
  wire [1:0] entering,auto_free;
  wire release_req=wr&&wa=='h2824&&!wbad;
  wire task_slot=job.lease[0];
  for(genvar k=0;k<2;k++)begin:g_release
    assign entering[k]=|(reader_enter&held[k]);
    // Seeing only a broad reservation is not evidence of consumption.
    // An armed page is immutable; the identity cannot change under watch.
    assign auto_free[k]=page_credit[k]&&watch[k]&&seen[k]&&resident[k]&&!tainted[k]&&
      !reader_fault&&!page_error[k]&&!(|(held[k]&(readers|reader_mask)))&&
      (state==IDLE||task_slot!=k);
  end
  wire [B-1:0] returning=(auto_free[0]?held[0]:0)|(auto_free[1]?held[1]:0)|
                         (release_req?held[wd[0]]:0);
  assign protect=held[0]|held[1];
  assign readable=(resident[0]?held[0]:0)|(resident[1]?held[1]:0);
  assign abort_page=tainted;
  assign signal_id=job.signal_id;
  assign segment_id=issued[7:0];
  wire [7:0] position=8'(first[job.ext[137:128]]+issued);
  assign part=plan[position];
  // A slot remains immutable until explicit release. Time or identity errors
  // never revoke an unrelated slot. A retryable release rejects busy readers.
  always_comb begin
    wbad=!enabled;rbad=!enabled;rd=0;
    if(enabled)case(wa)
      'h2800,'h2804,'h281c,'h2820:wbad=0;
      'h2808:wbad=lock_cfg||wd!=1||staged_gen<=epoch||(&img);
      'h2824:wbad=(resident[wd[0]]&&!tainted[wd[0]]&&!reader_fault&&!page_credit[wd[0]])||wd>1||watch[wd[0]]||!leased[wd[0]]||version[wd[0]]!=staged_gen||
        page[wd[0]]!=staged_page||!(resident[wd[0]]||tainted[wd[0]])||
        (state!=IDLE&&wd[0]==task_slot)||(|(held[wd[0]]&(readers|reader_mask)));
      'h28d0:wbad=wd>1||watch[wd[0]]||!resident[wd[0]]||reader_fault||
        version[wd[0]]!=staged_gen||page[wd[0]]!=staged_page||
        (|(held[wd[0]]&(readers|reader_mask)));
      'h2828,'h282c,'h2830,'h2834:wbad=state!=IDLE;
      'h2838:wbad=ARM||lock_cfg||epoch==0||wd[31:20]!=0||wd[10:0]==0||wd[10:0]>1024||
        wd[19:11]==0||wd[19:11]>256;
      'h283c:wbad=ARM||lock_cfg||wd!=1;
      'h2880:begin
        wbad=ARM||lock_cfg||nexpert==0||sealed_plan;
        if(directory<nexpert)begin
          if(!field_hi)wbad|=wd!=next_segment;
          else wbad|=wd==0||33'(wd)+next_segment>nsegment||
            (directory+1'b1==nexpert&&33'(wd)+next_segment!=nsegment);
        end else if(field==7)wbad|=!good;
      end
      default:begin
        if(wa inside {['h2840:'h2858],['h2860:'h2878]})wbad=lock_cfg||
          (224'(wd)<<(32*int'(wa[4:2]))>>B)!=0;
        else wbad=1;
      end
    endcase
    case(ra)
      'h2800:rd=epoch[31:0];'h2804:rd=epoch[63:32];
      'h280c:rd={24'd0,sealed_plan,tainted,state!=IDLE,resident,leased};
      'h2810:rd=cycle_no[31:0];'h2814:rd=cycle_no[63:32];'h2818:rd=img[31:0];
      'h28d4:rd={28'd0,seen,watch};
      default:rbad=1;
    endcase
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      epoch<=0;img<=0;cycle_no<=0;staged_gen<=0;staged_page<=0;masks<=0;efirst<=0;elimit<=0;
      nexpert<=0;nsegment<=0;directory<=0;current<=0;field<=0;field_hi<=0;
      entry<=0;next_segment<=0;sealed_plan<=0;
    end else begin
      cycle_no<=cycle_no+1;
      if(wr&&!wbad)case(wa)
        'h2800:staged_gen[31:0]<=wd;'h2804:staged_gen[63:32]<=wd;
        'h2808:begin
          epoch<=staged_gen;img<=img+1'b1;
          // The plan is bound to one generation and image. Re-arm by
          // reinstalling the table, not by reusing previous RAM contents.
          sealed_plan<=0;nexpert<=0;nsegment<=0;
        end
        'h281c:staged_page[31:0]<=wd;'h2820:staged_page[63:32]<=wd;
        'h2828:efirst[31:0]<=wd;'h282c:efirst[63:32]<=wd;
        'h2830:elimit[31:0]<=wd;'h2834:elimit[63:32]<=wd;
        'h2838,'h283c:begin
          if(wa=='h2838)begin nexpert<=wd[10:0];nsegment<=wd[19:11];end
          directory<=0;current<=0;field<=0;field_hi<=0;entry<=0;next_segment<=0;sealed_plan<=0;
        end
        'h2880:if(directory<nexpert)begin
          field_hi<=!field_hi;
          if(!field_hi)first[directory[9:0]]<=wd[8:0];
          else begin
            length[directory[9:0]]<=wd[8:0];directory<=directory+1'b1;next_segment<=next_segment+wd[8:0];
          end
        end else begin
          field<=field+1'b1;
          if(field!=7)raw[field]<=wd;
          else begin
            prev_bank<=dest;prev_end<=endrow[16:0];
            plan[entry[7:0]]<='{{raw[1],raw[0]},raw[2][15:0],raw[3][0],bank,raw[6][14:0],wd[4:0],service};
            banks[curr]<=(first_in_entry?'0:banks[curr])|(B'(1)<<(int'(raw[3])*2*F+bank));
            streams[curr]<=(first_in_entry?'0:streams[curr])|(32'b1<<wd[4:0]);
            if(last_in_entry)current<=current+1'b1;
            if(entry+1'b1==nsegment)sealed_plan<=1;
            entry<=entry+1'b1;
          end
        end
        default:if(wa inside {['h2840:'h2858],['h2860:'h2878]})masks[wa[5]][32*wa[4:2]+:32]<=wd;
      endcase
    end
  always_comb begin
    hold=0;done=0;failed=0;
    if(state!=IDLE)hold[owner]=1;
    if(state==REPORT)begin done[owner]=1;failed[owner]=job_err;end
    selected=0;found=0;
    for(int i=0;i<16;i++)requested[i]=valid[i]&&!hold[i]&&
      (desc[i].opcode==BG_WEIGHT_LOAD||desc[i].opcode==EXPERT_LOAD);
    for(int i=15;i>=0;i--)begin
      logic [3:0] n;
      n=rr+4'(i);
      if(!wr&&requested[n]&&(desc[n].opcode!=EXPERT_LOAD||
         (state==IDLE&&!engine_busy[n])))begin found=1;selected=n;end
    end
    choice=desc[selected];allowed=B'(masks[choice.mask_idx[0]]);
    expert=choice.opcode==EXPERT_LOAD;expert_no=choice.ext[137:128];
    hit=resident[choice.lease[0]]&&cache_valid[choice.lease[0]]&&
      cache_id[choice.lease[0]]==expert_no&&page[choice.lease[0]]==choice.ext[127:64]&&
      version[choice.lease[0]]==epoch&&held[choice.lease[0]]==allowed;
    legal=enabled&&!bad[selected]&&choice.lease<2&&choice.mask_idx<2&&
      (!ARM||choice.lease==choice.mask_idx)&&choice.reserved==0&&
      !choice.dep_id[6]&&!choice.signal_id[6]&&choice.hem==selected[3]&&
      epoch!=0&&choice.ext[63:0]==epoch&&choice.ext[127:64]!=0&&allowed!=0&&
      ((expert&&hit)||(!leased[choice.lease[0]]&&
        (version[choice.lease[0]]<epoch||page[choice.lease[0]]<choice.ext[127:64])&&
        !(|(allowed&protect))));
    if(expert)legal&=!ARM&&sealed_plan&&expert_no<nexpert&&choice.ext[255:171]==0&&
      !choice.ext[138]&&(streams[expert_no]&~choice.ext[170:139])==0&&
      (banks[expert_no]&~allowed)==0&&efirst<elimit&&cycle_no<elimit;
    else legal&=legal_transfer(choice,selected,V,F,ROWS)&&
      allowed[2*F*int'(choice.hem)+choice.bank]&&
      choice.ext[191:128]<choice.ext[255:192]&&cycle_no<choice.ext[255:192];
    if(legal&&(|(allowed&returning)))found=0;
    if(legal&&!(expert&&hit)&&(|(allowed&readers)))found=0;
  end
  wire dispatch=state==ISSUE&&cycle_no<elimit&&!page_error[task_slot];
  wire admit=found&&(!dispatch||selected!=part.port_no);
  // A newly reserved Bank wins over a same-edge unprotected request. No per-
  // transaction response is synthesized for a child until its actual commit.
  always_comb begin
    segment=job;segment.opcode=BG_WEIGHT_LOAD;segment.stream=part.stream;
    segment.hem=part.hem;segment.bank=part.bank;segment.row=part.row;segment.row_step=1;
    segment.addr=part.addr;segment.stride=V;segment.count=part.count;
    segment.ext[191:128]=efirst;segment.ext[255:192]=elimit;
    offer=0;invalid=0;child=0;taken=0;
    for(int i=0;i<16;i++)begin
      int target;
      target=2*F*(i/8)+desc[i].bank;
      command[i]=desc[i];
      if(valid[i]&&!hold[i]&&!requested[i]&&
          (desc[i].bank>=2*F||(!(admit&&legal&&allowed[target])&&!returning[target])))begin
        offer[i]=1;
        invalid[i]=bad[i]||desc[i].bank>=2*F||
          (protect[target]&&!(desc[i].opcode==DIRECT_STORE&&readable[target]));
      end
    end
    if(admit)begin
      if(expert)taken[selected]=1;
      else begin offer[selected]=1;invalid[selected]=!legal;end
    end
    if(dispatch)begin
      command[part.port_no]=segment;offer[part.port_no]=1;child[part.port_no]=1;invalid[part.port_no]=0;
    end
  end
  wire issued_now=dispatch&&accepted[part.port_no];
  wire allocate=admit&&legal&&(expert?!hit:accepted[selected]);
  logic [255:0] responses;
  always_comb begin
    responses=0;page_error=0;
    for(int i=0;i<16;i++)if(page_done[i])begin
      if(child_done[i])begin
        if(!pending[seg_done[i]]||responses[seg_done[i]]||returned[seg_done[i]])page_error[slot[i]]=1;
        responses[seg_done[i]]=1;
      end
      if(port_err[i])page_error[slot[i]]=1;
    end
  end
  always_ff @(posedge clk_i or negedge rst_ni)
    if(!rst_ni)begin
      owner<=0;state<=IDLE;leased<=0;resident<=0;tainted<=0;held<=0;rr<=0;
      watch<=0;seen<=0;page_free<=0;
      version<=0;page<=0;job<='0;issued<=0;total<=0;cache_valid<=0;
      job_err<=0;pending<=0;returned<=0;cache_id<=0;
    end else begin
      // Even a selected slot that is waiting for readers must yield.
      if(|requested)rr<=selected+1'b1;
      page_free<=0;
      if(wr&&!wbad&&wa=='h28d0)watch[wd[0]]<=1;
      for(int s=0;s<2;s++)begin
        if(watch[s]&&entering[s])seen[s]<=1;
        if(watch[s]&&reader_fault)begin
          watch[s]<=0;seen[s]<=0;
          if(seen[s]||entering[s])begin tainted[s]<=1;resident[s]<=0;end
        end
        if((release_req&&wd[0]==s)||auto_free[s])begin
          page_free[s]<=resident[s]&&!tainted[s]&&!reader_fault;
          held[s]<=0;leased[s]<=0;resident[s]<=0;tainted[s]<=0;cache_valid[s]<=0;
          watch[s]<=0;seen[s]<=0;
        end
      end
      if(allocate)begin
        held[choice.lease[0]]<=allowed;leased[choice.lease[0]]<=1;
        version[choice.lease[0]]<=epoch;page[choice.lease[0]]<=choice.ext[127:64];
      end
      for(int i=0;i<16;i++)if(page_done[i]&&!child_done[i]&&!port_err[i])
        resident[slot[i]]<=1;
      for(int s=0;s<2;s++)if(page_error[s])begin tainted[s]<=1;resident[s]<=0;end
      pending<=pending&~responses;returned<=returned|responses;
      case(state)
        IDLE:if(admit&&expert)begin
          job<=choice;owner<=selected;job_err<=!legal;
          issued<=0;total<=length[expert_no];returned<=0;pending<=0;
          state<=(!legal||hit)?REPORT:ISSUE;
        end
        ISSUE:if(page_error[task_slot]||cycle_no>=elimit)begin
          tainted[task_slot]<=1;job_err<=1;state<=DRAIN;
        end else if(issued_now)begin
          pending[issued[7:0]]<=1;issued<=issued+1'b1;
          if(issued+1'b1==total)state<=DRAIN;
        end
        DRAIN:begin
          if(page_error[task_slot])job_err<=1;
          if(pending==0)begin
            if(!job_err&&!tainted[task_slot]&&issued==total&&$countones(returned)==total)begin
              resident[task_slot]<=1;cache_valid[task_slot]<=1;cache_id[task_slot]<={1'b0,job.ext[137:128]};
            end else begin tainted[task_slot]<=1;job_err<=1;end
            state<=REPORT;
          end
        end
        REPORT:state<=IDLE;
        default:state<=IDLE;
      endcase
    end
endmodule
