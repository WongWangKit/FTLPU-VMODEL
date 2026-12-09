// SXM Macro v1, LSB-first. Reservoir holds at most three physical ISA words.
module lpu_sxm_macro_decoder #(parameter T=4, ROT=0, localparam B=$clog2(T), SB=T<=4?2:3, NB=13+SB)(
 input wire clk,rst_n,word_valid_i,output wire word_ready_o,input wire [95:0] word_i,input wire word_last_i,
 output wire context_valid_o,input wire context_ready_i,output wire [175:0] context_o,
 output wire done_o,fault_o);
 typedef enum logic [3:0] {HEADER,SKIP,DICTN,DICT,BASE,RUNLEN,TEMPLATE,SCHEDULE,EXT_TARGET,
   FIRST,DELTA,TAIL,DONE,FAULT} state_t;
 state_t st;
 logic [287:0] buf_q;
 logic [8:0] used;
 logic last_q,seen,wide;
 logic [2:0] nd,idx;
 logic [21:0] dict[0:6];
 logic [23:0] remaining;
 logic [16:0] run_left;
 logic [1:0] shape;
 logic [15:0] operand;
 logic [31:0] base,previous_end,ni,di,no_,do_;
 wire [2:0] symbol=!buf_q[0]?0:!buf_q[1]?1:!buf_q[2]?3'd2+buf_q[3]:
   3'd4+{buf_q[3],buf_q[4]};
 wire [2:0] prefix=symbol==0?1:symbol==1?2:symbol<4?4:5;
 wire escape_delta=symbol==7, escape_wide=buf_q[5];
 wire [31:0] delta=escape_delta?(escape_wide?buf_q[6+:32]:{10'b0,buf_q[6+:22]}):
   ((symbol<nd)?{10'b0,dict[symbol]}:32'd0);
 wire [32:0] start_at={1'b0,base}+(st==DELTA?{1'b0,delta}:33'd0);
 wire [63:0] inner_span=64'(ni-1)*di, outer_span=64'(no_-1)*do_;
 wire [64:0] end_at=65'(start_at)+65'(inner_span)+65'(outer_span);
 wire schedule_bad=!ni || !di || !no_ || !do_ || (no_>1 && do_<=inner_span) ||
   |start_at[32] || |end_at[64:32] || (seen && start_at<=previous_end);
 wire bad_delta=st==DELTA && ((symbol>=nd && !escape_delta) ||
   (escape_delta && (escape_wide? |buf_q[69:38]: |buf_q[41:28])));
 wire [16:0] run_count=buf_q[0]?17'd1+{1'b0,buf_q[16:1]}:17'd1;
 wire [NB-1:0] native_op=buf_q[1+:NB];
 wire [SB-1:0] shift=native_op[13+:SB];
 wire [1:0] shape_in=buf_q[1+NB+:2];
 wire [31:0] ic=32'(buf_q[10:0])+1, ig=32'(buf_q[18:11])+1;
 logic [8:0] need;
 always_comb begin
   case(st)
     DICTN:need=3; DICT:need=36; BASE:need=32;
     RUNLEN:need=buf_q[0]?17:1;
     TEMPLATE:need=1+NB+(buf_q[0]?0:4);
     // At offset 95, three words expose only 193 contiguous bits. Consume
     // the 192 schedule bits before requesting the last two target bits.
     EXT_TARGET:need=2;
     SCHEDULE:need=wide?192:shape==1?29:shape==2?36:shape==3?65:0;
     DELTA:need=escape_delta?(escape_wide?70:42):prefix;
     default:need=0;
   endcase
 end
 wire emitting=st==FIRST || st==DELTA;
 wire parsing=(st>=DICTN && st<=DELTA);
 wire enough=(used>=need);
 assign context_valid_o=emitting && enough && !schedule_bad && !bad_delta;
 assign context_o={start_at[31:0],ni,di,no_,do_,operand};
 wire accept=context_valid_o && context_ready_i;
 wire consume=parsing && enough && (!emitting || accept);
 wire [8:0] retained=used-(consume?need:9'd0);
 // Never feed an input valid combinationally back to its ready.
 assign word_ready_o=!last_q && (st==HEADER || st==SKIP || ((parsing||st==TAIL) && retained<=192));
 wire push=word_valid_i && word_ready_o;
 assign fault_o=st==FAULT;
 assign done_o=st==DONE;
 always_ff @(posedge clk or negedge rst_n)begin
   if(!rst_n)begin st<=HEADER;buf_q<=0;used<=0;last_q<=0;seen<=0;
     previous_end<=0;base<=0;ni<=1;di<=1;no_<=1;do_<=1;operand<=0;
     nd<=0;idx<=0;wide<=0;shape<=0;remaining<=0;run_left<=0;
   end else begin
     if(push)last_q<=word_last_i;
     if(parsing || st==TAIL)begin
       buf_q<=(buf_q>>(consume?need:0)) | (push?({192'b0,word_i}<<retained):288'd0);
       used<=retained+(push?9'd96:9'd0);
     end
     if(parsing && !enough && last_q)st<=FAULT;
     else case(st)
       HEADER:if(push)begin
         remaining<=word_i[27:4];
         if(!word_i[0] || word_i[3:2]!=1 || |word_i[95:28])st<=FAULT;
         else if(!word_i[1] || word_i[27:4]==0)st<=word_last_i?DONE:SKIP;
         else st<=DICTN;
       end
       SKIP:if(push && word_last_i)st<=DONE;
       DICTN:if(consume)begin nd<=buf_q[2:0];idx<=0;st<=buf_q[2:0]!=0?DICT:BASE;end
       DICT:if(consume)begin
         dict[idx]<=buf_q[21:0];idx<=idx+1'b1;
         if(|buf_q[35:22])st<=FAULT;else if(idx+1==nd)st<=BASE;
       end
       BASE:if(consume)begin base<=buf_q[31:0];st<=RUNLEN;end
       RUNLEN:if(consume)begin run_left<=run_count;st<=run_count>remaining?FAULT:TEMPLATE;end
       TEMPLATE:if(consume)begin
         wide<=buf_q[0];shape<=shape_in;ni<=1;di<=1;no_<=1;do_<=1;
         if(ROT)operand<=16'(native_op);
         else operand<={1'b1,2'b0,native_op[12:0]};
         if((native_op[12] && (native_op[4:0]==31 || native_op[10:6]==31)) ||
            (ROT?32'(shift)>=T:shift!=0) || (!buf_q[0] && |buf_q[3+NB+:2]))st<=FAULT;
         else st<=SCHEDULE;
       end
       SCHEDULE:if(consume)begin
         st<=seen?DELTA:FIRST;
         if(wide)begin
           ni<=buf_q[0+:32];di<=buf_q[32+:32];no_<=buf_q[96+:32];do_<=buf_q[128+:32];
           st<=(|buf_q[64+:32] || |buf_q[160+:32])?FAULT:EXT_TARGET;
         end else begin
           if(shape[0])begin ni<=ic;di<=ig;if(|buf_q[28:19])st<=FAULT;end
           if(shape==2)begin
             no_<=32'(buf_q[8:0])+1;do_<=32'(buf_q[23:9])+1;if(|buf_q[35:24])st<=FAULT;
           end else if(shape==3)begin
             no_<=32'(buf_q[37:29])+1;do_<=(ic-1)*ig+32'(buf_q[52:38])+1;if(|buf_q[64:53])st<=FAULT;
           end
         end
       end
       EXT_TARGET:if(consume)st<=buf_q[1:0]!=0?FAULT:seen?DELTA:FIRST;
       FIRST,DELTA:if(enough)begin
         if(schedule_bad || bad_delta)st<=FAULT;
         else if(accept)begin
           previous_end<=end_at[31:0];base<=start_at[31:0];seen<=1;
           remaining<=remaining-1'b1;run_left<=run_left-1'b1;
           if(remaining==1)st<=TAIL;else if(run_left==1)st<=RUNLEN;else st<=DELTA;
         end
       end
       // Exactly the padding of the final physical word may remain.
       TAIL:if(used>=96 || buf_q!=0 || push)st<=FAULT;else if(last_q)st<=DONE;
       default:;
     endcase
   end
 end
endmodule
