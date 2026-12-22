package lpu_dma_transfer_checks_pkg;
  import lpu_dma_abi_pkg::*,lpu_dma_topology_pkg::*;
  function automatic logic legal_transfer(input d_desc_t d,input int port_no,v,f,rows);
    logic [65:0] last;
    logic [48:0] last_row;
    last=66'(d.addr)+66'(d.count-1'b1)*66'(d.stride)+v-1;
    last_row=49'(d.row)+49'(d.count-1'b1)*49'(d.row_step);
    if(d.opcode==INDEXED_LOAD)begin
      if(d.ext[1:0]!=0||d.ext[63:42]!=0||d.ext[95:64]==0||d.ext[95]||
         d.ext[255:96]!=0||d.stride!=v||d.count>512/v)return 0;
      last=last+(66'(d.ext[95:64]-1'b1)<<9);
    end
    return d.opcode<=BG_WEIGHT_LOAD&&d.hem==port_no/8&&d.stream==fixed_sr(port_no%8)&&
      d.bank<2*f&&d.count!=0&&d.count<=rows&&d.row_step!=0&&!d.row_step[15]&&
      last_row<rows&&last[65:64]==0&&d.addr%v==0&&
      (d.count==1||(d.stride!=0&&d.stride%v==0))&&
      d.reserved==0&&!d.dep_id[6]&&!d.signal_id[6];
  endfunction
endpackage
