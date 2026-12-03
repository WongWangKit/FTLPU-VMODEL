# Product boundary transport: Wave V2
实际入口 [rtl/lpu_top.sv](../rtl/lpu_top.sv) 的 TRANSPORT_WAVE，默认 0，与 ENABLE_PEER 同时置 1 生效。详见跨仓唯一[软件主契约](../../FTLPU-SOFTWARE/docs/PEER_DMA_HANDOFF.md)。一个普通 DMA、一个 decoded Peer，按 (half,2×slice+bank) 保留到本端结果 ACK；同时同键分胜者、不同键可同拍收。Wave 握手后锁 owner 和 hemisphere 至真实 retire，在途不能转给另一客户端；RR 仅实际握手翻转，busy 不是返回选择信号。SRF 和 MEM 执行时序未变。两端均有 valid 不保证请求的依赖顺序；未见成功完成不得发布依赖。
 
静态任务、权重/租约、Expert、Native96 Peer 走独占边界，机器码执行不复用 decoded 命令。单 Native Wave、单向量 Peer，不承诺双 half 同时发射。协议 reload 排空不等于带旧 AXI 响应的异步硬复位。参照 r03 包中的 CONTRACT、逐拍 trace 和产品回归。

## r04 模块与准入边界
lpu_top 以同一时钟连接五个产品子模块。`lpu_transport_context_admission` 比较当拍/已保留的键并持有准入 RR；`lpu_transport_wave_arbiter` 独占 held、在途 owner/half 和 Wave RR；`lpu_transport_native_router` 只做组合字段及返回路由；`lpu_peer_subsystem` 包装原 decoded 和 Native96 前端、ARM 和外部链路；`lpu_transport_control` 提供执行、LOAD/START、排空许可。没有新流水级或对外端口。
- Wave 并发资格仅为普通**线性** LOAD/STORE 与 decoded Peer。Indexed 单独工作；即使 Bank 不同也不能与 Peer 同持，一直保留到本端结果 ACK。空闲时同时申请 Indexed 与 decoded 时先收 Indexed；不将该特例推广为线性 DMA 的固定优先级。
- Peer LOAD 的任务类型在 command table 接受合法 endpoint LOAD 时绑定，而非首次 iMEM write。LOAD 同拍写入第一条 endpoint descriptor 也受限制。数据 DMA 等 DDR 时可以启动普通程序预取，但 Peer image LOAD 等 Context/结果、Wave 和原边界排空。正在加载 Peer image 时不得反向收普通 DMA。
- 若先启动只有 REFILL 的未分类窗口，然后才给出第一条 Peer LOAD 表项，且普通 DMA 仍持有 Context，表项本身反压至结果消费。普通类型、已有 Peer 类型、错误检查、显式 COMMIT queue identity 和原机器码 START/ARM 语义仍在原 controller。延迟表项时 valid 和字段必须保持。
