`timescale 1ns/1ps
module lpu_vxm_format_map_tb;
  logic [95:0] word[8];wire [7:0] legal,supported;
  wire [14:0] cfg[8];wire [31:0] imm[8];wire [6:0] inst[8];
  int checked;
  for(genvar q=0;q<8;q++)begin
    lpu_vxm_sequential_decoder #(.QUEUE_ID(q)) dut(.word_i(word[q]),
      .legal_o(legal[q]),.supported_o(supported[q]),.nop_o(),.nop_cycles_o(),
      .local_o(inst[q]),.global_o(cfg[q]),.repeat_count_o(),.repeat_phase_o(),
      .immediate_valid_o(),.immediate_o(imm[q]));
  end
  task automatic check(int precision,output_type,source,op,expected_format,bit accepted);
    for(int q=0;q<8;q++)begin
      logic [53:0] c;c=0;c[3:0]=op;c[6:4]=q==0?source%8:0;c[52]=q==0&&source==8;
      c[9:7]=q==0?source%8:6;c[53]=q==0&&source==8;
      c[10]=precision;c[12:11]=output_type;c[13]=q==7;c[18:17]=2;c[50:19]=1;
      word[q]={8'b0,32'h3f800001,c,2'b0};
    end
    #1;
    // Ingress restrictions apply to the head; Previous/Immediate followers
    // remain individually supported, but the complete bundle is rejected.
    if(legal!==8'hff || (accepted ? supported!==8'hff : supported[0]!==1'b0))
      $fatal(1,"format accept precision=%0d output=%0d source=%0d op=%0d legal=%h supported=%h",precision,output_type,source,op,legal,supported);
    if(accepted)begin
      for(int q=0;q<8;q++)begin
        if(cfg[q][9:8]!==2'(expected_format))$fatal(1,"compute format q=%0d",q);
        if(expected_format==2 && imm[q]!==32'h3f800001)$fatal(1,"FP32 immediate truncated");
        if(expected_format!=2 && imm[q]!==32'h00003f80 && expected_format==1)$fatal(1,"BF16 immediate");
      end
      if(source==5 && cfg[0][7:0]!==8'h11)$fatal(1,"BF16 ingress");
      if(source==8 && cfg[0][7:0]!==8'h66)$fatal(1,"FP32 ingress needs two halves");
      if(source==4 && cfg[0][7:0]!==8'h00)$fatal(1,"FP16 ingress");
    end
    checked+=8;
  endtask
  initial begin
    check(0,1,4,1,0,1); // legacy FP16 ADD
    check(1,0,4,1,2,1); // FP16 widened into FP32
    check(1,0,5,1,2,1); // BF16 widened into FP32
    check(1,0,8,1,2,1); // full FP32, including low mantissa
    check(1,3,8,0,1,1); // explicit BYPASS cast, no arithmetic substitution
    check(1,3,5,0,1,1);
    check(0,1,5,1,0,0); // no BF16 -> FP16 converter exists in the core
    check(1,3,8,1,1,0); // cannot pretend FP32 ADD + BF16 cast is BF16 ADD
    check(1,2,8,0,2,0); // INT8 output remains unsupported
    check(0,0,4,1,0,0);
    check(1,3,8,0,1,1);
    word[0][87:56]=32'h3f808000;word[1][87:56]=32'h3f818000;word[2][87:56]=32'h00010000;
    #1;if(imm[0]!==32'h3f80||imm[1]!==32'h3f82||imm[2]!==0)$fatal(1,"BF16 RNE/FTZ immediate");
    word[0][95]=1;#1;if(legal[0]||supported[0])$fatal(1,"reserved bits accepted");
    for(int q=0;q<2;q++)begin
      logic [53:0] c;c=0;c[3:0]=q==0?4:0;c[6:4]=q==0?4:0;c[9:7]=q==0?4:1;
      c[10]=1;c[12:11]=1;c[13]=q==1;c[16:14]=4;c[50:19]=1;
      word[q]={8'b0,32'b0,c,2'b0};
    end
    #1;if(legal[1:0]!==2'b11||supported[1:0]!==2'b11||cfg[0]!==0||cfg[1]!==0||inst[0]!==4||inst[1]!==0)
      $fatal(1,"legacy exact NEG/BYPASS compatibility");
    $display("PASS VXM_FORMAT_MAP checked=%0d RNE_FTZ=3 reserved=1 legacy_exact=2",checked);
    $finish;
  end
endmodule
