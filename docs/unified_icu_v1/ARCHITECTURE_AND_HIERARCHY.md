# 产品层次／物理所有权
```
lpu_top
 ├ lpu_dma_shared_axi ↔ DDR：AR/R 程序 ID0 或数据 ID1–7；AW/W/B 数据写
 ├ lpu_program_axi_read ↔ lpu_program_control_system
 │   └ lpu_program_load_subsystem
 │       ├ lpu_program_loader (命令页、REFILL、SEAL、COMMIT、END)
 │       ├ lpu_program_load_path → Instruction DMA / config FIFO / reassembly / word FIFO
 │       └ scope 分发、两侧回执信用、待 PRIME 目录
 ├ lpu_fu_subsystem_cluster
 │   ├ g_distribute[2] → relay_chain[7] → 16/16/16/16/16/16/8 个 bank 端口
 │   │                              └ 外缘 MXM (5 streams) 和 SXM
 │   ├ 中央 VXM (8 private iMEM)，Peer 独占装载为专用旁路
 │   ├ QCTL global → 两侧七段区域控制存储 → 228 个 endpoint/controller
 │   └ 单物理 MEM/SRF → 本地 MXM/VXM/SXM；无第二份计算数据 SRAM
 └ Data DMA / Weight Window / Expert Loader / Peer / Context & Wave arbiter → 同一 MEM
```
半球内从端点写入而不是从 AR/R 或进入 Relay 产生 MEM 回执。同一次 scope=BOTH 在东西两侧独立握手。西/东的同序保证见 Loader 报告。程序不占数据 SR。每个 FU 的全局 START 由现有 epoch/transport 与依赖共同决定；QCTL 只控制自己的逻辑时钟，不能冻结已经发出的 Wave。
