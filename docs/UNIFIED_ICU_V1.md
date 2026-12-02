# 统一 ICU 集成基线（分支验收中）
产品入口是 rtl/lpu_top.sv。rtl/filelist_product.f 是生产源清单，运行 python sim/program_load/update_filelist.py 更新仿真和 RTL Explorer 清单。禁止从整个 rtl/ 通配装入历史同名实现。
单共享 AXI 的程序读经 Load Path、字重组和有限队列分发。MEM 通过两个七级链写本地 iMEM；只有实际写入才计数。程序端的 WRITE/PRIME 控制位与命令控制器的 REFILL/SEAL/END 不在同一层。Peer 使用排他的 Native96 目标。Data DMA 与各 FU 共享唯一数据 MEM/SRF。
228 队列中前 220 号保留；PARAM_LOAD 220–223、BACKEND 224–227。局部时钟上的 WAIT 不暂停已启动物理 Wave。集中原子事件生效与区域控制表存储并存。
验收依据是交付包内两张能力矩阵、原始运行 Trace 和 TEST_MATRIX.csv，历史演示、兼容 MXM 执行和产品 count-free MXM 结果不得互相代签。
