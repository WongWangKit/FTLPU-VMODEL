# MIU v0.3：产品 RTL 手动 VCS 验收

当前产品 `lpu_top` 只使用 MIU 多 AXI。旧 P0 / 单口 loader 的历史验收取重构前版本；不参与本版 PASS 计数。

## 运行：一次编译，多用例复用

VCS 使用原生 Linux、Python 3.9+ 及 64 位许可证，当前目录为 VMODEL 根目录，scratch 在仓外。Windows 可用下方 XSim 入口运行权重功能回归。以下命令不会下载工具或数据。

```sh
export OUT=/var/tmp/ftlpu-miu-v03-$USER
python3 -B sim/miu/run_vcs.py --acceptance --plan
# 当前产品矩阵（不需要旧 P0 DPI）
python3 -B sim/miu/run_vcs.py --acceptance --scratch "$OUT"
# 最先定位性能门槛 / 仅对一个失败区间开 FSDB
python3 -B sim/miu/run_vcs.py --m 4 --t 2 --cases W2 --scratch "$OUT"
python3 -B sim/miu/run_vcs.py --m 6 --t 4 --cases W3_PREFILL --scratch "$OUT" --fsdb 4300 4550
```

`+CASE` 是运行期输入；普通与 FSDB 调试的缓存分开。Linux 所有会话共享 `/var/tmp/ftlpu-simulation-v1.lock`。

## 参数与数据路径

|物理 AXI 口 M|缺省 D:I|D 引擎 / I 引擎|每半球 D 上下文分布|每半球 Wave / 指令写入口|每口 Desc/I/D RX，32 B/beat|外部接收池 payload 总计|
|---:|---|---|---|---|---|---|
|4|3:1|4 / 2|3+3|6 / 1|16 / 64 / 128|26 KiB|
|6|4:2|6 / 4|2+3+3|8 / 2|同上|39 KiB|
|8|6:2|8 / 4|2+3+2+3|10 / 2|同上|52 KiB|

- **D：**每环独立预取 FIFO → Direct LOAD / 已获租约的后台权重和专家段共用多上下文读引擎；STORE 和 Indexed KV 仍使用标量 mover。物理 AXI 口、RT 和 Q 未增加。每个上下文独立预留接收空间，按 4 KiB、突发上限和可用额度拆请求；LPU16 对齐的一个 32 B R 可同拍收两个 16 B 向量。bank、stream 与行步长沿用授权，不为制造并行改写地址。
- **权重页何时可用：**不同槽的 BG 可以并行；同一槽的连续 BG 命令仍串行。片上专家扫描器整表预检后，向该环及其对半球配对引擎提前发后续段；同引擎有 bank 或 stream 冲突则等。不同段在途、到窗和 MEM 返回独立记账，只有所有专家段退休才发布整页；失败时停止发布、等待已承诺工作排空，租约须显式退休。一次仅扫描一个专家任务。这里没有承诺 W2 对普通连续读的 GB/s 门槛同样适用于 MoE。
- **I：**实际 DDR 字节 → NI 突发读引擎 → 各半球独立 256 bit 写接口 → 每个 MEM bank / 物理 MXM 的五类本地队列。每槽有私有存储和独立的原宏译码/调度上下文；SEAL 检查实写范围，PRIME 等待实际可执行前缀。旧槽调度排空并且 MEM R1 或 MXM 物理尾部安全后才切换；首条何拍取决于镜像，首条到期为 0 才要求翻槽边沿实际发射。未加 SXM/VXM 双槽。 SXM 每半球 T/P 各有单槽；VXM 中央八队列经东半球 I 口。对每个装入的队列执行 LOAD/SEAL/PRIME，再对组内一员 ARM 同组启动。
- **同步：**各环按显式事件及资源所有权运行；不以“整个 AXI 空闲／全片程序停止”为准入条件。Wave 需要调度端给出覆盖完整波前的 bank 与 SR 授权；已经启动的波前继续排空。本台在指定的无冲突资源布局上用真实消费、SR、SRAM 测通路，不代替通用编译器日历验证。P 从独立 TCM 读描述符，连接物理 Peer 端点，不借东侧指令 loader。
- **ARM=0**：片上专家表扫描、全段预检、驻留命中、权重双槽和自动模式。**ARM=1**：不例化 D-Ring 专家查表器和自动调额器，ARM 负责预检并把一个专家展开为一批 BG；硬件仍守住跨段身份、窗口、实写和失败不发布。这里测 MMIO 主机事务，不是启动 ARM CPU／固件。

## Windows：权重并发功能回归

在本机 LPU 工作树、Vivado 的 `bin` 已在 PATH 时执行：

```powershell
python -B sim/miu/run_weight_xsim.py --m 4 --t 2
python -B sim/miu/run_weight_xsim.py --m 6 --t 4
python -B sim/miu/run_weight_xsim.py --m 4 --t 2 --arm 1 --cases BG_PAR,BG_EXPIRE
python -B sim/miu/run_weight_xsim.py --m 4 --t 2 --cases W4_PAR,W4,D_ORDER,W4_INDEX,DATA_ERR
python -B sim/miu/run_weight_xsim.py --m 6 --t 4 --cases W4_PAR,W4
python -B sim/miu/run_weight_xsim.py --m 4 --t 2 --cases FU_LOCAL,FU_DIAG,FU_LUT_COLLISION,P_PLANE,W1,HOL,BALANCE
```

前三行使用真实 MMIO、D-Ring、MIU、DDR 返回和生产权重逻辑。MEM 接收端用可停顿、延迟 7 拍的返回夹具，逐向量核对 bank、stream、row 和每个字节。BG_PAR / EXP_PAR 阻塞老 stream，让年轻段先写完，要求 CQ 和页事件仍不提前；EXP_CROSS 把后一段放到对侧；EXP_SERIAL 检查同一 stream 不并发；EXP_BAD 要求错误末段导致零 payload AR；BG_EXPIRE / EXP_RERR 检查失败页和健康页隔离、排空。

W4_PAR 在真实 `lpu_top` 禁用第一条 SR 的许可，检查第二段 41 个 MEM 向量写返回、第一段 0 个返回时，页仍不可见。放开第一条 SR 后必须完成两次 STORE，逐字节检查 DDR 和页外保护字节。W4 保留原同流专家 + 索引 KV 混合；原 shared-DMA 用例 36 已退役。所有用例经共用 Windows Job 队列，快照按源码和配置复用；日志在命令打印的 D 盘目录。

### 2026-12-04：产品顶层 XSim 观测

|配置|W4_PAR：老段 / 后段实写返回；此时 CQ|解锁后 STORE 核对|原 W4 混合用例有效流量 / 周期 / 吞吐|
|---|---|---:|---|
|LPU16，M=4，ARM=0|0 / 41 个向量；0|1,312 B|10,240 B / 1,076 拍 / 4.758 GB/s|
|LPU32，M=6，ARM=0|0 / 41 个向量；0|2,624 B|19,456 B / 1,840 拍 / 5.287 GB/s|

W4_PAR 证明同一环中后一专家段可以先写完。W4 混合用例的两个专家段使用同一 bank/stream；表中吞吐包含索引读、权重搬运和结果写回，不是独立权重读峰值，也不是相对旧 RTL 的加速比。

## 验收矩阵和失败条件

双通道 DDR4-3200 是**周期服务模型**：500 MHz、每通道每 5 拍可服务 8 个 32 B beat，两通道读写合计上限 51.2 GB/s；基础读 35–50 拍、写响应 25–35 拍，仲裁、返回乱序与反压可增加实际延迟。十进制 GB/s = 有效字节数 / (观测拍数 × 2 ns)。

|用例|路径、观察位置和硬判据|
|---|---|
|W1|两种真实 packed 镜像；检查实际 MEM/MXM 指令、逻辑与物理发射边沿、跨 4 KiB、运行中的 shadow 写、具备翻槽资格的首边沿、tick 0 首发与两个段的末发。COLD_LOAD 单列冷启动至真实 PRIME、写口反压和镜像字节，不把旧段执行时间当作 DDR 延迟。|
|W2|每一原生上下文从独立 bank/stream 搬 960 个向量。全部预热后测 **1024 拍**，分子只取成功的原生末 tile 退休字节；读窗口禁止外存写。M4 ≥40.96 GB/s、M6/M8 ≥43.52 GB/s，任一低于即 FAIL；随后真实 STORE 逐字节比对及页外保护。LPU16 各引擎都必须实际发生双向量接收。|
|W3 / W3_PREFILL|前者同跑 I、D、后台权重与活跃切模式，要求尚有线上读债务、提交后下一边沿掩码正确。后者用 DDR→D→SRAM 的 8 组字节作为 MEM READ 源：真实 MXM 完成 PARAM/LOAD/DEQUANT/COMPUTE/BACKEND，两段各 512 个 token；逐列逐 lane 检查 FP32 和连续 tag，并检查首段执行内有后台权重实发与 shadow 实写。两段用不同 BF16 激活（2、3），不是检查全零或 TB 代算。它是 Prefill 矩阵微基准，不是完整 Transformer 图。|
|W4 / W4_INDEX|同时提交 BG、两段专家权重与索引 KV；观察物理 AR、驻留命中不重搬、错误末段不得产生先前段 payload AR、过期窗口排空且不发页，STORE 回读数值。ARM=1 改由 CPU 送首段/末段 BG。|
|W5_REF / W5 / W5_COMPARE|注入不可归属 RID 隔离一口；在两个独立真实产品顶层以相同门铃、故障口和 DDR 条件运行，只改变 D 的 1000 拍准入，**同一窗口 I 保底口 R 握手数不得比对照少**。另检 shadow 可归属 R 错、IRQ、旧段继续逐拍执行和重装；分开判定 SRAM 和 DDR 事件。|
|HOL / BALANCE|同一 MIU、独立 DDR 服务模型的归因实验：先验证 D 确曾借 I 口，再要求 I 需求到保底 AR ≤32 拍；对比 D 消费者冻结 1000 拍时 I 服务。K=3/5/6/7 在可容纳该 K 的档位跑折叠取模及按信用选口，对每个健康口用 **abs(K×beats[p]−total) / total <5%**；坏口不得分到任何拍。|
|DATA_ERR / QCTL|R、B 可归属错不得粘滞隔离、不发成功事件、所有 B 回收后干净重装；健康通路逐字节正确。QCTL 走产品 228 队列：跨东西真实 WAIT、同相边沿、多播收据回写方可 START，拒绝旧代同 tag。|
|D_ORDER|在同一 D 环撤去头描述符的 stream 授权，要求第二个 bank 已经物理退休 32 个向量而环 CQ 仍为 0；恢复后按序发布三个事件，第三项复用第一项的原 stream，再回读三份数据。|
|I_RECOVERY|真实 AR 被接收后，取消在途 shadow 并排空；故意给一次合法 AXI 返回但损坏的 96 bit 镜像，要求真实 PRIME 失败；旧槽照常执行、D 回写正确，再装干净段，检查仅重置已排空环的计数。|
|P_PLANE / P_PAIR|P 从本地 TCM 取描述符。两片分别有真实顶层与 DDR；A 的 D LOAD→P SEND→链路→B 的 P RECV→原生实写→D STORE，逐字节对照、检查前后保护字节及信用。发送握手不充作远端提交。|
|历史接口|旧 P0、v41 Peer 和经典程序 loader 不纳入本矩阵。保留的断言、替代场景和未迁移项见 [切换清单](MIU_ONLY_CUTOVER.md)。|

旧 MEM/VXM 的四份不可变输入在 `fixtures/`，来自原 Unified ICU V2 包 `inputs/r02/W_mem_enabled` 和 `inputs/resume02/ZF_vunit`；保留原数据值，仅规范化换行。

P95/P99 是 I 物理 AR 握手到同口、同 ID 的 RLAST 握手的最近秩分位数。实测前不要用上限换算或静态展开宣称达标。比较 M 需固定 T 和 ARM，核对数值通过，再比较 W1–W4 有效 GB/s 和 P99。

## 驱动 ABI：只列本次路径使用的 CSR

- 32 位 AXI-Lite，允许 AW/W 独立到达；自然对齐、整字写。`0x0000` 从最低 nibble 起 M、MD0、MI0、ND、NI、W、槽数；bit28=双槽、29=ARM。`0x0004/08/0c` 模式/两侧配额；`0010/14/18/1c` 策略/高低水位/隔离；`0100/0120+4p` 各物理口 R/W。
- I/D/P 环为 `1000/2000/3000+0x40*c`，固定 ABI 槽（无实例槽 RAZ/WI），+0/4 基址、+8 log2 环容量、+12 捕获头、+16 尾门铃、+20/24 CQ/错误累计。I 环 +36 写 1 取消正在搬运的镜像并排空已承诺 AR，空闲取消返回 SLVERR。各环 +40 写 1 仅在完全退休后重置该环序号，不复位已发布的槽或其他平面。头只代表完整捕获，不代表业务成功；失败不能靠等待成功事件回收。I/P 描述符 32 B、D 64 B，小端字段见 `lpu_miu_cfg_pkg`。I 环 +28 写 `{kind[3:0],queue_id[7:0]}`，+32 读中选目标：bit31 命中、[5:3]/[2:0] 槽1/0 状态，7/6 为活动有效/编号、8 实际执行或尾部排空、9 物理安全边界、10 活动槽错。FREE/FILL/SEALED/WARM/PRIMED/ACTIVE/BAD = 0…6。
- BG/Expert：`2800/04` 代次，`2808` 绑定，`280c` 租约/驻留/忙/污染，`2810/14` 物理时间、`2818` 镜像，`281c/20/24` 退休页及槽。专家窗口 `2828…2834`，`2838/3c` 表几何/清表，`2840…2858、2860…2878` 两组 bank mask，`2880` 连续写 u32。D 描述符 BG 扩展区依低至高为 generation/page/win_first/win_limit 四个 u64；lease bit0=槽，[2:1]=0 单段 / 1 首 / 2 中 / 3 末。ARM 直通分段要求 mask_idx=槽号，仅末段标记成功页事件；窗口或传输失败的页需显式退休，不能续段补发成有效页。
- `4000/04` 事件低高字 W1S，`4008/0c` W1C；`4010/14` IRQ mask / sticky status (W1C)。I 错在 [3:0]、D 在 [15:8]、Peer 在 [17:16]、QCTL 在 bit24。单 bit 事件复用前先清，再绑定；不把 bit 电平当成代次。
- `4100…411c` 写 228 位参与队列掩码；`4120/24/28` 代次及 tag，`412c` arm（bit31 立即、[5:0] 源事件、[13:8] 收据产生的目的事件）。`4130…4148` 状态、收据数、tag、代次及物理拍。单个未返回绑定不覆盖；`4150…4164` 配区域/装载 96 bit QCTL 记录，`4168` 模式 / run / epoch clear，`416c` 撤销尚未发送的绑定。实际 fabric receipt 才发布目的位。
