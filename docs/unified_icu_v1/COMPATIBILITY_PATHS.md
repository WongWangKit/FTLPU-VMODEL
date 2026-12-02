# 兼容范围与退出条件
|保留路径|为什么保留 / 如何选|不能据此声称|
|---|---|---|
|五路 MXM Native event|已发行的 128-bit payload+timing 镜像；独立于128-bit packed macro，命中同一物理目标时只选一种编码。|所有非 main 镜像已转换|
|中央 Native VXM 与 LUT|产品原生 calendar 附带局部/全局/LUT 事件；Raw96、Native 的目录重复/混装由 control system 拒绝，共用一个执行 slice。|八路所有 dtype 和指令均可执行|
|Raw96 的既有 FP16 流 NEG/BYPASS|解码器只接受限定字段的原镜像；无舍入算术，不把一般 FP32 藏在截位之下。|完整 FP32|
|Peer Native96|独立装载、先 endpoint 再配对 MEM、独占；保持 lane 与 SR 各自位宽。|普通 MEM 或通用 Peer Macro|
|LEGACY_MXM 非产品测试配置|原三队列投影基准，原产品参数保护拒绝 LEGACY_MXM。|默认 count-free 产品投影结果|
退出条件：正式工具链可生成替代镜像，逐个比较 issue/retire/数值，确认无剩余调用者后再删。
