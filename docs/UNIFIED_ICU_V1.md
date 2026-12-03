# 统一 ICU 集成基线（分支验收中）
规范入口：[外部命令和目的地址](unified_icu_v1/PROGRAM_ABI_MAPPING.md)、[装载到退休](unified_icu_v1/CONTRACT.md)、[228 路队列控制](unified_icu_v1/QCTL_228_CONTRACT.md)、[层次](unified_icu_v1/ARCHITECTURE_AND_HIERARCHY.md)、[兼容例外](unified_icu_v1/COMPATIBILITY_PATHS.md)、[三仓接口](unified_icu_v1/CMODEL_SOFTWARE_HANDOFF.md)。证据文件名指同版交付 ZIP 内的报告和原始 Trace。

MEM 使用 96-bit Macro 并保留控制 bit1 的使能语义；MXM 五路可由区域 QCTL 单独停放和共同放行，区分释放、发射与计算退休。SXM 采用两字 Native Calendar，不声称支持任意 Raw96 转置镜像。VXM 在每队列验证 Raw96 的同一次译码生成 91-bit 执行配置；32-bit 时间戳决定 dispatch，配置 FIFO 入队、FU 配置和 Execute 是后续独立握手。保留兼容 Native128 日历，同一绑定内与 Raw96 互斥。合法 ISA 字若不被执行部件支持，报错且不启动。
产品入口是 rtl/lpu_top.sv。rtl/filelist_product.f 是生产源清单，运行 python sim/program_load/update_filelist.py 更新仿真和 RTL Explorer 清单。禁止从整个 rtl/ 通配装入历史同名实现。
单共享 AXI 的程序读经 Load Path、字重组和有限队列分发。MEM 通过两个七级链写本地 iMEM；只有实际写入才计数。程序端的 WRITE/PRIME 控制位与命令控制器的 REFILL/SEAL/END 不在同一层。Peer 使用排他的 Native96 目标。Data DMA 与各 FU 共享唯一数据 MEM/SRF。
228 队列中前 220 号保留；PARAM_LOAD 220–223、BACKEND 224–227。局部时钟上的 WAIT 不暂停已启动物理 Wave。集中原子事件生效与区域控制表存储并存。
验收依据是交付包内两张能力矩阵、原始运行 Trace 和 TEST_MATRIX.csv，历史演示、兼容 MXM 执行和产品 count-free MXM 结果不得互相代签。
