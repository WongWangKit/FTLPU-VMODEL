// One armable, generation-owned notification. An actual fabric receipt, not
// QCTL ingress READY, publishes done_evt. No lossy pulse across backpressure.
module lpu_qctl_config_csr import lpu_dma_abi_pkg::*; (
  input logic running,quiescent,
  input logic clk_i,rst_ni,enabled,write_en,input logic [15:0] wa,ra,input logic [31:0] wd,
  output logic wbad,rbad,output logic [31:0] rd,input logic [63:0] events,
  output logic [63:0] release_event,output qout_t q,input qin_t fb
);
  typedef enum logic [1:0]{EMPTY,ARMED,OFFER,RECEIPT} st_t;
  st_t st;logic [255:0] mask;logic [63:0] gen,epoch,stamp;logic [31:0] tag,last_tag,receipts;
  logic [63:0] last_gen;logic [5:0] source,dest;logic arm,immediate,clr,partition,loadword,consume;
  wire idle=st==EMPTY&&!q.pv&&!q.lv;
  logic [5:0] pair_words;
  wire receipt_match=st==RECEIPT&&fb.receipt&&fb.tag==tag&&fb.generation==gen&&!fb.fault&&!q.receipt_error;
  assign q.receipt_ready=receipt_match;
  wire packet_target=q.packet_qid<208&&fb.active[q.packet_qid]&&q.packet_index!=0&&q.packet_index<=16;
  assign q.mask=mask[227:0];assign q.gen=gen;assign q.tag=tag;assign q.event_v=st==OFFER;
  assign release_event=receipt_match?(64'd1<<dest):0;
  always_comb begin
    wbad=!enabled;arm=0;immediate=wd[31];clr=0;partition=0;loadword=0;consume=0;
    if(enabled)case(wa)
      'h4100,'h4104,'h4108,'h410c,'h4110,'h4114,'h4118,'h411c:
        wbad=!idle||(wa=='h411c && wd[31:4]!=0);
      'h4120,'h4124:wbad=!idle||running||q.run||epoch!=0;
      'h4128,'h4150,'h4154,'h4158,'h415c,'h4160:wbad=!idle;
      'h412c:begin wbad=!idle||fb.fault||gen==0||gen!=epoch||mask==0||
        |(mask[227:0]&~fb.active)|||(wd&32'h7fffc0c0)||(!immediate&&events[wd[5:0]])||
        events[wd[13:8]]||(!immediate&&wd[5:0]==wd[13:8]);arm=!wbad;end
      'h4164:begin wbad=!idle||!q.load_mode||!(wd inside {1,2})||
        (wd==1&&(gen==0||(epoch!=0&&gen!=epoch)||q.queue_id>=228||q.count==0||q.count>16||
                   int'(q.base_idx)+int'(q.count)>512));
        partition=!wbad&&wd==1;loadword=!wbad&&wd==2;end
      'h4168:begin wbad=running||(!idle&&!(wd==4&&fb.fault))||
        !(wd inside {0,1,2,4})||(wd==2&&!fb.primed)||
        (wd==1&&(!fb.route_idle||q.run))||
        (wd==4&&(!quiescent||(!fb.fault&&(!fb.route_idle||(q.run&&!fb.done)))));clr=!wbad&&wd==4;end
      // Abort an unsent binding only. An accepted token remains fabric-owned.
      'h416c:begin wbad=st!=ARMED||wd!=1;consume=!wbad;end
      // Bind source number and signal to an ordinary multicast. One reserved
      // route per producer. The mask and tag are loaded, not runtime payload.
      'h4170:wbad=!idle||!q.load_mode||!fb.route_idle||!quiescent||gen!=epoch||epoch==0||mask==0||
        |(mask[227:0]&~fb.active)||wd[4:0]>=24|||(wd&32'hffffc0e0);
      'h4174:wbad=!idle||!q.load_mode||gen!=epoch||epoch==0||mask==0||
        |(mask[227:0]&~fb.active)||wd!=1;
      // The packet address, both complete physical words and the write
      // strobe are distinct. A token is never an execution completion.
      'h4180:wbad=wd[31:13]!=0||wd[7:0]>=208||!fb.active[wd[7:0]]||
        wd[12:8]==0||wd[12:8]>16||epoch==0;
      'h4184,'h4188,'h418c,'h4190,'h4194,'h4198:wbad=!q.load_mode||!packet_target;
      'h419c:wbad=wd!=1||!q.load_mode||gen!=epoch||!packet_target||!(&pair_words);
      'h41a0:wbad=!(running||q.run)||!packet_target||gen!=epoch||fb.fault;
      default:wbad=1;
    endcase
    rd=0;rbad=!enabled;
    case(ra)
      'h4100,'h4104,'h4108,'h410c,'h4110,'h4114,'h4118,'h411c:rd=mask[32*ra[4:2]+:32];
      'h4120:rd=gen[31:0];'h4124:rd=gen[63:32];'h4128:rd=tag;
      'h4130:rd={23'd0,fb.fault,fb.done,fb.primed,q.run||running,q.load_mode,q.lv,q.pv,st};
      'h4134:rd=receipts;'h4138:rd=last_tag;'h413c:rd=last_gen[31:0];'h4140:rd=last_gen[63:32];
      'h4144:rd=stamp[31:0];'h4148:rd=stamp[63:32];default:rbad=1;
    endcase
  end
  always_ff @(posedge clk_i or negedge rst_ni)if(!rst_ni)begin
    st<=EMPTY;gen<=0;epoch<=0;tag<=0;mask<=0;source<=0;dest<=0;receipts<=0;stamp<=0;
    last_tag<=0;last_gen<=0;q.run<=0;q.clear_epoch<=0;q.load_mode<=0;q.pv<=0;q.lv<=0;
    q.count<=0;q.queue_id<=0;q.base_idx<=0;q.word_addr<=0;q.word_data<=0;
    q.bind_route<=0;q.bind_barrier<=0;q.producer<=0;q.signal_num<=0;
    q.receipt_error<=0;q.packet_write<=0;q.packet_release<=0;pair_words<=0;
    q.packet_qid<=0;q.packet_index<=0;q.packet_header<=0;q.packet_native<=0;q.packet_token<=0;
  end else begin
    q.clear_epoch<=0;
    q.packet_write<=0;q.packet_release<=0;
    if(fb.receipt&&!receipt_match&&!q.clear_epoch)q.receipt_error<=1;
    q.bind_route<=0;q.bind_barrier<=0;
    if(q.pv&&fb.pr)begin q.pv<=0;epoch<=gen;end
    if(q.lv&&fb.lr)q.lv<=0;
    if(st==ARMED&&events[source])st<=OFFER;
    if(st==OFFER&&fb.er)st<=RECEIPT;
    if(receipt_match)begin st<=EMPTY;receipts<=receipts+1;last_tag<=fb.tag;last_gen<=fb.generation;stamp<=fb.edge_stamp;end
    if(write_en&&!wbad)begin
      if(arm)begin source<=wd[5:0];dest<=wd[13:8];st<=immediate?OFFER:ARMED;end
      if(consume)st<=EMPTY;
      if(partition)q.pv<=1;if(loadword)q.lv<=1;
      case(wa)
        'h4100,'h4104,'h4108,'h410c,'h4110,'h4114,'h4118,'h411c:mask[32*wa[4:2]+:32]<=wd;
        'h4120:gen[31:0]<=wd;'h4124:gen[63:32]<=wd;'h4128:tag<=wd;
        'h4150:begin q.queue_id<=wd[7:0];q.base_idx<=wd[16:8];q.count<=wd[21:17];end
        'h4154:q.word_addr<=wd[8:0];'h4158:q.word_data[31:0]<=wd;
        'h415c:q.word_data[63:32]<=wd;'h4160:q.word_data[95:64]<=wd;
        'h4168:begin q.load_mode<=wd==1;q.run<=wd==2;
          if(clr)begin
            st<=EMPTY;q.pv<=0;q.lv<=0;epoch<=0;q.clear_epoch<=1;
            q.receipt_error<=0;pair_words<=0;q.packet_index<=0;
          end
        end
        'h4170:begin q.bind_route<=1;q.producer<=wd[4:0];q.signal_num<=wd[13:8];end
        'h4174:q.bind_barrier<=1;
        'h4180:begin q.packet_qid<=wd[7:0];q.packet_index<=wd[12:8];pair_words<=0;end
        'h4184,'h4188,'h418c:begin
          q.packet_header[(wa[3:2]-1)*32+:32]<=wd;pair_words[wa[3:2]-1]<=1;
        end
        'h4190,'h4194,'h4198:begin
          q.packet_native[wa[3:2]*32+:32]<=wd;pair_words[wa[3:2]+3]<=1;
        end
        'h419c:begin q.packet_write<=1;pair_words<=0;end
        'h41a0:begin q.packet_release<=1;q.packet_token<=wd;end
        default:;
      endcase
    end
  end
endmodule
