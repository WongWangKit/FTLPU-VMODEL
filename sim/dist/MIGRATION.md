# f81b97e → 固定接点：旧断言和代码处置

当前单源入口：通用 FIFO 深度/回绕/满队同拍出入/占用/复位由 fifo_contract_tb 检查；真实描述符由 dist_control_tb 检查。运行 sim/dist/run_cleanup_units.py 还会检查 RECIP、RSQRT。旧 host 与共享 AXI 的 14 份顶层断言原样隔离，见 [逐类映射及覆盖边界](../legacy/README.md)。

两条基线中的 rtl/dma_native 树均为 0b4169630260356d420f71f6fdb4c949b4c8abdc。
完整路径、传递引用及对象表在 learn/axi_sr_20261213/v34/results/closure01/{uses.txt,*.json}。
下列 D=ddata_tb（d2），N=dist_native_tb（n03/n04），C=dist_control_tb（c2），均已用新实现 XSim。产品级补证见同批 W3、dist_system_tb。新旧事务检查可对照，不主张逐个旧种子等价。

|退休源（.sv）|旧入口及检查|现役断言与差别|
|---|---|---|
|dma_store_lane_context|dma_store_lane_context_tb + 专用 f 和 run_final_regression 的 DMA CONTEXT：忙时不换上下文，结束才可用|D.g_model.store_context、store_hold、store_prev，逐行/字节、独立 AW/W 背压；独立标量描述符口退休|
|lpu_dma_return_order|dma_order_tb、shared_axi 下的 u_returns，逆序返回仍按序交付、错误和无泄漏|D 延迟 ID0、倒序选 ID、检查行/字节及 CQ 信号顺序、RX128 和错误归属；旧 Q9/RT19 几何不再适用|
|lpu_dma_shared_axi|unified_shared_axi_contention_tb：共享选择不漂移、W 早于 AW、未知 RID/BID 隔离|D 检查 ar_prev/aw_prev/w_prev、wfirst、旧响应不恢复；新 I/D 分口，不再比较旧共享优先级或固定 ID|
|lpu_dma_data_channel|data_window_tb / run_window、scheduled_weight_load、历史 MIU planes|D 实际 AR/AW、4 KiB、按 byte、错误、迟到 ID、Store 计数；旧实验使用冻结原件|
|lpu_dma_mem_wave|data_window_tb、weight_schedule_tb、scheduled 路由|N 按发射逐拍恢复命令、固定接点、回执、失 tile；系统检查真实末 tile 和回读|
|lpu_dma_weight_window|data_window_tb、weight_schedule_port、MIU load_contexts|N 首末边界、过期、撤销、错代、槽位；D 绝对期限、读者、污染|
|lpu_dma_weight_schedule_port|scheduled_weight_load 内 issuer|D A/B 双页、代次、掩码、读回、错误回收；旧 calendar 指令接口改为计划 CSR|
|lpu_dma_scheduled_weight_load|weight_schedule_tb / run_calendar：固定时刻、步长、页号、授权、尾部排空|D 专家与单段、失败/回收、索引；N 截止，W3 物理 SRAM；不保留旧 C++ 镜像接口|
|lpu_dma_expert_loader|MIU weight_ctrl|D 1/8/32/256 段、跨侧、同口、命中、错序、错误兄弟段取消|
|lpu_transport_context_admission|lpu_transport_freeze_tb|N 同 Bank 不抢走已授权波，C 信用和 CQ 不重用；全片 admission 与交替 1100 次判据退休|
|lpu_transport_wave_arbiter|freeze_tb、wave_checks：4096 次 owner 保持、撤销、公平、返回|N 逐发射记账、双上下文同拍、竞争、释放、提前 END，D 稳定背压；旧全片互斥、严格逐波轮转、program_busy 排斥 D 与当前并发目标相反，不沿用|

sim/dma_native/run_product_p0.py 将旧 shared_dma_system_tb 的已撤销端口与外部 build 库绑定，旧入口退休。保留 audit_product_p0.py 离线日志检查及 p0_driver_dpi.cpp 对已有历史 TB 的 DPI 源，不运行它们，不声称跨仓动态链接通过。原代码按完整 SHA 经 git_inputs.py 取得，不能直接启动旧裸 xvlog 脚本。历史 P0 的外部库、镜像和对应更早产品版本未在本轮复现。
