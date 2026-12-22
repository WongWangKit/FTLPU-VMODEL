# v3.4 基线、归属和产品接口（§5.1–5.2）

> 本文是 07a983f → f81b97e 的历史记录，旧名只用于查档。当前产品读 [审核入口](README.md)。更正：W3 的 182 拍是 Peer 观察窗，46 / 36 是权重请求握手拍而非提交数。baseline.py 现在经 git_inputs.py 读取固定 Git 对象，不用切换分支。

## 版本与实测分界

- 正式目录：`C:/Users/huazh/Desktop/LPU/lpu_src/FTLPU-VMODEL`
- 分支：`main`
- 源 HEAD：`07a983fd16a090a1ca5a5e8e0b16321666133316`
- 开始时仅 `?? docs/修改方案/`，未纳入补丁。历史链接用 `git show 07a983f:<相对路径>` 核对，不在当前工作树检出。行为仿真使用 Vivado 2023.2，1ns/1ps。物理拍编号和仿真时间不能当成器件可实现频率。

原 MIU 取自修改前产品清单，路径 `D:/LPU-scratch/axi34_01/`。各项的 `manifest.json`、`sim/attempt1/{config.json,invocation.json,run.log,snapshot.txt}` 分别记录原清单与输入、工具与顺序源码哈希、运行参数、仿真记录和缓存键。P_PAIR 另据 W3_PREFILL 配置逐项核对旧编译输入（见 pair.py）。未开启额外随机种子；TB 确定性构造，DDR 为 `sim/miu/ddr4_dual_channel.sv`。W3 是混合负载，不能替代双芯片叠加全算子的 §5.5 用例。

|原版用例|配置、输入和实测结果|
|---|---|
|peer：W3|M6 T4，10771 拍，读 83968 B、写 61440 B，原 TB 口径 6.667533 GB/s；32 个 I 延迟样本 p95/p99=332/345 拍。FU 有效窗 182 拍，46 个权重提交中 36 个发生在 Peer 窗内，Peer 传输 6 次。TB 检查通过。|
|pair：P_PAIR|原双物理顶层接口，1255 ns 结束，通过。旧版没有逐拍输出哈希，不补造数值。|
|W3_PREFILL|第 1383 拍硬件错误，compute=0。旧 TB 将半球、前端、MEM、MXM 错误聚合，凭该日志不能把根因指到某个 Bank。没有合法的 Prefill 性能分数。|
|ffn → ffn02|SmolLM2 层 0 的 32×576 → 1536 → 576，原 E3S4 的 M6 T4 ARM0，CASE=DB WIDTH=48 DOWN=18 STRATEGY=4 STOP=0，原版含 gap。首轮退出码 1，无完整 PASS；复跑逐文件核对原快照 9976b346…，未重新展开。复跑 67 段，638901 拍，742 个描述符、137592 次 Native 发射及回执，独立数值与路由核验通过。|
|原压力、专家链、全图 KV|旧 R04 压力使用改造的指令装载路径，去 gap 对照也不是 stock RTL。旧压力 550857/390125 拍、FFN 554563/603089 拍仅供查阅 `learn/axi_sr_20261213/r04_pressure/results/restart_03/FINAL.md`，不能作为本版本对照。未建立原版整套多专家和全图 KV 的同条件基线。|

复现脚本在 `learn/axi_sr_20261213/v34/`：`baseline.py <ffn|W3_PREFILL|peer> <新批次目录>` 仅允许原始 HEAD 且 rtl 和 sim 无差异，不能在已改树上补造。已有冻结输入可用 `frozen.py <原批次/ffn> <全新输出目录>`，或 `pair.py <原批次> <全新输出目录>`。两者仅用于历史比对，不参与新产品构建。原版独立参考使用 R03 的权重、量化模型及 route checker。

## 归属表

|07a983f 实例 / 职责|本版归属与处置|验证入口|
|---|---|---|
|lpu_top.u_program_load，复用校验、解包、FIFO|保留路径，改成四链各双 Context 和独立读 burst，删除旧 controller；distribute_system、Relay 同步迁移；删 distributor 和空置 elastic stage|i_loader、bparallel_load/relay、native_chain、dist_system|
|u_miu_planes 下动态选口、gearbox、分配池、writer、历史单向波道|删除交换面；u_data 下各口独立 RX/TX、读写、按序退休。半球 u_mem_subsystem.u_native_transport 统一 D/P、两个方向和 Bank 互斥|ddata、dist_native、dist_system|
|集中权重控制、load_contexts|迁入 u_data.pages：两槽、专家目录、读者/尾波、索引、整页结果。动态索引读取仍属本口|ddata；详见 DATA.md 的断言映射|
|旧 CSR、desc_fetch、Peer ring|替换为 u_ctrl、g_tcm[0..2].u_fetch。旧 QoS 模式与借口用例无产品对应项|dist_control、dist_system|
|单 u_peer_subsystem|保留真实端点，g_peer[0..3].u_port.u_peer_subsystem，固定端口和独立 Native 接点|dist_system --pair|
|u_qctl_fabric、集中表、旧 relay|移除；半球七站本地控制，顶层 gen_qctl.coordinator 做配置、归约与同步。保留控制指令、目录和 CSR 配置兼容|七个 qctl_run 用例、dist_system|
|两个 u_half、MEM/SRF、MXM、SXM、VXM|保留，接本地事件、实写确认和原生波道，原计算路径不经 AXI|native_chain、dist_system|
|miu_system_tb、miu_qos_tb、bparallel_mixed_peer_tb、miu_weight_parallel_tb|移出并删除旧 DUT 专用 TB，保留旧版可追溯入口；覆盖不等价的缺口见 README|sim/miu/static_check.py、sim/dist/；未保留模拟旧模式|

## 产品接口

默认 `PRODUCT_PROFILE=1, ENABLE_QCTL=1, ENABLE_PEER=1, ENABLE_SOC_ARM_CTRL=0, T=4`。T=2 也支持，依次给出 **T4 / T2**：每侧 52 列、104 单口 Bank，8192 / 1024 向量行，V=32 / 16 B；每侧 MXM 2 / 1；MEM iMEM 3136 / 320、MXM 8192 / 16384、SXM 1024、VXM 1536 / 256 字。M=6 仅为旧 I 链分区函数的内部常量，不是可复用的外部端口数。lpu_miu_cfg_pkg 是共享 ABI；同名调试口和 CSR 前缀不表示有旧交换器。单时钟；外部必须提供可信复位、同域握手和窗口计划。

* 每侧固定 2I、8D、2P；D0..7 依次对应 SR24–29、18、19，P0/1 对应 30、31。方向独立，SR16/17 没有外设接点。P lane 字段不选 SR。旧 E31→W19 须显式安排接收至 W31 的 MEM 暂存，再由本地 MEM 指令读出 W19；不支持原任意 SR 单跳时延。remote_node 非零、SR/侧不匹配或越界直接失败。
* 三路 TCM 接口按类保序，按发起次序返回，I/P 一拍、D 两拍。Direct Push 顺序 I、东D、西D、东P、西P，256b，lane 是类内局部序号；D 低半先占 CQ 和槽，必须在同 lane 送高半才可见。每队列 8 项直推预算，未结清时不混 Ring。无乱序 TCM 或 CDC 适配器。ARM CAP 位和权重权限见 DATA.md；启动仍由可信 CSR 主机执行，不提供独立 CPU 或总线防火墙。
* CSR 32b 对齐、全字节写，非法访问 SLVERR。`0x0` CAP=03041004，ARM 加 bit29。I/D/P 基址 1000/2000/3000，步长 0x40，+00/04 外存描述符环基址，+08 log2 深度 1..16，+0c head，+10 tail/doorbell，+14 CQ，+18 错误累计，+1c 无退休年龄，+28 写 1 静默清计数。环以 CQ 为回收界，CQ 为单调计数，非逐项写回内存。
* `0x20` 写 1 START、2 静默清段，24 状态，28 首错；30 无退休超时，0 禁用；100、180 分别按口记录 R/W 握手。4000/04 软件置位，4008/0c 清位，63:62 由完成/可启动硬件覆盖。4010 IRQ mask、4014 sticky W1C：0..23 失败、24 QCTL、25 隔离、26 Native、27 TCM、28 超时、29 依赖。超时只报警，不销毁在途数据。非法边界、未知 ID、不可确认的响应须隔离、外部排空后可信复位，不能用清段替代。
* `4200+4*dst` 写 (tag<<8)|src，编号 0..3 I、4..19 D、20..23 P、24/25 PAGE_FREE；一对一静态绑定、16 项成功/失败有序状态，配置拒环，4280 写 1 仅空闲且无债务清理。未绑定事件走兼容位图。QCTL 定向路由与旧原子入口分别见 QCTL.md。
* `window_i[h]`：端点 0..9、方向 store、槽 0/1、Bank、gen64、phase_id、seq、first、limit、quota。代次/阶段/序号按方向严格递增，首次允许全零身份；同身份加相同槽和 Bank，将 first/limit/quota 全置 0 是撤销，停止新发、在途照常完成。过时、重复、非法窗口报错。released 按 2×(端点+10×store)+slot 回应，软件在返回前保存身份。phase_start 后物理拍从 0 起，逻辑 CE 不参与。d=15−floor(bank/8)，Load / Store 最晚占用偏移为 1+d+T / 1+2d+T，发射当拍须满足 first ≤ now 且 now+偏移 < limit；回执再晚一拍。有效飞行深度 21/36，硬件记录阵列按统一上界展开。竞争同 Bank 时阻止当前 owner 无限续发，先排尾波再轮转。当前实现为半球内组合判定，未完成按 Group 寄存的物理 grant 往返。

## 跨仓交接（只读核对）

- SOFTWARE：`C:/Users/huazh/Desktop/LPU/lpu_src/FTLPU-SOFTWARE`，分支 product/c2c-dma-stage12，HEAD 05ff535a528d020979907e6a05d8971596dde61d。现有 LogicalKernelGraphToSchedule.cpp 的 20+p 策略、runtime/src/runtime/weight_prefetch_plan.cpp 和 c2c_weight_pager.cpp 的通道选择需要变成按侧固定口；binary.cpp 的 QCTL/transport ordinal 须保留。生成新目录、窗口、QCTL I-Desc 和依赖绑定；先检环、冲突、最低配额、过期与单跳时限。不能仅改 stream 字段后复用旧镜像。
- CMODEL：`C:/Users/huazh/Desktop/LPU/lpu_src/FTLPU-CMODEL`，分支 product/c2c-dma-stage12，HEAD 274d4c4b922f6e7529a3ccd08781ef5070f4e4ab。include/ftlpu/icu/distributed_queue.hpp 可对照指令语义；未据此宣称支持本版物理口、事件时序或镜像。两仓均未修改、未仿真。

## 原版全层核验

ffn02 在 2026-12-16 01:47:59 正常退出。按相邻段首拍切分（含交接）：启动 272，Gate/Up 286090，SwiGLU 56351，Down 296188，合计 638901 拍。首段 Down 20852 拍。原脚本 84934656 MAC；三组各 49152 个 Gate、Up、SwiGLU 元素及 18432 个 Down 元素，共 165888 个，按 R03 量化参考容差判定 0 个超限。前三者最大绝对误差各 4.76837e−7，Down 为 5.72205e−6。最终输出 SHA256 `6361bbacfc23f537a3d6886ba668d936fcfda0d69ea811349fd9b41120e59535`。Down 的旧 CSV gu_oracle 列填零，不能用 TB 的 nonbit=1024 判断 Down 错误；按独立端到端量化模型仍有 13307 个浮点结果逐位不同，不宣称逐位相等。详见实验目录 `results/miu_final/results/e3_full_ffn/ffn02/{numeric.json,route_check.csv,witness.csv}`。这是旧 MIU 的基线，不是本版的性能结果。
