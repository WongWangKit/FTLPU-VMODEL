# B-Parallel：MIU 同步指令装载集成

正式树：`C:\Users\huazh\Desktop\LPU\lpu_src\FTLPU-VMODEL`；分支 `main`；起点 `c855dd4aaba7ea2ee6065a0b8c4cc936c27e8764`。开工时工作树干净。本轮不暂存、不提交、不推送，不综合。

## 数据路径与约束

| 物理 AXI 口 | I 读客户端总数 | 每半球 128-bit 链 | Bank、MXM、SXM 和中央 VXM 的分区 |
|---:|---:|---:|---|
| 4 | 2 | 1 | 每条链服务本半球全部合法队列；中央 VXM 只在东侧分流。 |
| 6 / 8 | 4 | 2 | MEM bank、MXM 实例及东侧 VXM queue 按编号奇偶；SXM transpose 走偶链，permute/rotate 走奇链。不存在的 MXM 实例拒收。 |

每个 I-ring 只服务一个半球的一条链。加载前先校验所有权、队列号、数据格式、字节数、目的深度及地址溢出；错链不自动改路、不发 AR。每路把字节范围变为对齐的 256-bit MIU 读突发，单路按序，一次一个突发，不跨 4 KiB；多路可以同时读。首末有效字节进入本路 DMA 与重组 FIFO，生成 96-bit（MEM/SXM/VXM，strb=7）或 128-bit（MXM，strb=15）记录。外部 DDR 地址是字节地址；目标地址是对应队列的 iMEM 字地址，不共享地址单位。

半球的 R0…R6 每级有两个弹性记录槽。一段满会向上游反压；已接受记录不被覆盖。每级覆盖至多 16 个相邻 bank；双链时每条只连接其中最多 8 个；R6 另接 MXM/SXM。中央 VXM 在 Relay 前分流，不占半球链。物理写端点排空后才发该队列的 PRIME；该 PRIME 到达端点并排空后才退休描述符。某队列 CQ 前进与所有队列已预热是两个不同条件。

## 软件控制面

- I-ring 保持 32 B 描述符（不与 64 B D-ring 描述符混用）；ring `i` 的基址是 CSR `0x1000+64*i`。写 base、log2 项数、tail 门铃；读取 +20 的 CQ 生产计数与 +24 的错误计数。命令 0=LOAD_IMEM、3=WAIT_EVENT、4=SIGNAL_EVENT、5=END_PROGRAM；每条**参加本段**的链最后发 END，不用给空链发假描述符。
- `0x24` bit0=可以 START、1=running、2=done、3=first_fault.valid。向 `0x20` 写 1 请求全局 START；写 2 在 I 链已排空且程序未运行时复位程序段。未满足条件返回 SLVERR。运行中不接新的 I 门铃；D/P 有自己的准入和完成边界。
- `0x28` 是粘滞首错：valid[31]、kind[21:18]、queue[17:10]、code[5:0]；复位段才清除。能定位到队列的装载/译码错保留队列身份；多个队列共用的执行核/SR 运行故障记为 kind=15、queue=255、code=12，具体来源由原有 FU 故障端口给出，不能从该值猜测某条队列。未识别为有效页不发 START。事件 62=可 START、63=执行已排空。两位由硬件维护。
- 逻辑周期从同一次 START 计数；QCTL 有效队列仍服从原有队列门控与局部时钟。段切换用执行排空、清段、重装再 START，无异步 shadow swap 承诺。D 平面权重双槽及 Expert Loader 保留，与单槽指令 SRAM 是两件事。I 积压字节/AR 等待送回原自动配额控制器；不能用 Relay 的仿真吞吐替代 DDR 持续带宽。

## 回归入口

Vivado 2023.2 的 `bin` 在 PATH，Python 有 `pyslang` 和本机统一队列依赖。SXM/对角线单元用与 Icarus 相同的最小有序文件集创建 XSim 快照，不因无关顶层改动重新展开。以下入口使用桌面的 `learn/common` 准入与按内容哈希的 XSim 快照，在 D 盘创建新的输出目录：

```powershell
.\sim\miu\run_bparallel_xsim.ps1 -Out D:\LPU-scratch\bparallel_review_01
python -B sim/miu/bparallel_results.py D:\LPU-scratch\bparallel_review_01
```

Relay TB 核对每条链的顺序、背压容量、两半球的最后一组 bank、中央旁路和错链；Load TB 核对非对齐 DDR 源跨页后的每一个字节、最后一字、PRIME、错误锁存和不发 AR。产品 TB 通过真实 AXI-Lite I 门铃和 DDR 装载本地 SRAM，按实际 FU 入口计数；对角线、SXM、LUT 和 MXM 金值没有改成从被测模块生成。native_chain 的主数值链与 STREAM_MXM 使用同一快照；外部文件驱动的 VXM、SXM 等模式有独立适用范围。依赖旧 Host 命令端口/旧 WriteTap 的历史模式不构成本轮产品通过证据。

## 本轮文件清单（相对正式工作树）

**新增**（其中 prime_window 是移动，原位置在删除列表）：
- `rtl/icu/icu_program_load/lpu_program_read_burst.sv`
- `rtl/icu/lpu_program_prime_window.sv`
- `sim/miu/bparallel_mixed_peer_tb.sv`（在 W3 的真实计算/权重窗口接入 Peer）
- `sim/miu/bparallel_results.py`
- `sim/miu/run_bparallel_xsim.ps1`
- `sim/program_load/bparallel_load_tb.sv`
- `sim/program_load/bparallel_relay_tb.sv`
- `sim/program_load/filelist_bparallel_load.f`
- `sim/program_load/filelist_bparallel_relay.f`
- `docs/B_PARALLEL_MIU_INTEGRATION.md`

**修改**：
- `README.md`（当前产品入口与历史单 AXI 说明分开）
- `sim/miu/MIU_ONLY_CUTOVER.md`（为历史说明标明适用基线）
- `docs/icu_module_hierarchy.md`
- `rtl/core/lpu_hemisphere.sv`
- `rtl/filelist_product.f`
- `rtl/icu/filelist_icu.f`
- `rtl/icu/icu_mem/lpu_mem_subsystem.sv`
- `rtl/icu/icu_program_distribute/lpu_program_distribute_relay.sv`
- `rtl/icu/icu_program_distribute/lpu_program_distribute_relay_chain.sv`
- `rtl/icu/icu_program_distribute/lpu_program_distribute_system.sv`
- `rtl/icu/icu_program_load/lpu_program_load_config_fifo.sv`
- `rtl/icu/icu_program_load/lpu_program_load_path.sv`
- `rtl/icu/icu_program_load/lpu_program_load_pkg.sv`
- `rtl/icu/icu_program_load/lpu_program_load_reassembler.sv`
- `rtl/icu/icu_program_load/lpu_program_load_system.sv`
- `rtl/icu/icu_program_load/lpu_program_load_word_fifo.sv`
- `rtl/icu/icu_sxm/lpu_sxm_subsystem.sv`
- `rtl/icu/icu_vxm/lpu_vxm_subsystem.sv`
- `rtl/lpu_top.sv`
- `rtl/vxm/lpu_vxm_slice.sv`（仅拆开程序运行状态与静态 LUT 的复位域；不改 ALU、指令格式及 LUT 数值逻辑）
- `rtl/mem/lpu_mem_subsystem.sv`
- `rtl/miu/lpu_miu_cfg_pkg.sv`
- `rtl/miu/lpu_miu_csr.sv`
- `rtl/miu/lpu_miu_dma_planes.sv`
- `scripts/lint.ps1`
- `scripts/lint.sh`
- `scripts/test_sxm_mem_buffered.py`
- `sim/filelist.f`
- `sim/filelist_program_integrated.f`
- `sim/miu/README.md`
- `sim/miu/check_historical_roots.py`
- `sim/miu/compile_manifests_xsim.py`
- `sim/miu/filelist.f`
- `sim/miu/miu_qos_tb.sv`
- `sim/miu/miu_system_tb.sv`
- `sim/miu/miu_weight_parallel_tb.sv`
- `sim/miu/run_vcs.py`
- `sim/miu/run_weight_xsim.py`
- `sim/miu/static_check.py`
- `sim/program_load/native_chain_tb.sv`
- `sim/program_load/run.py`
- `sim/program_load/run_fu_chain.ps1`
- `sim/program_load/top_profile_tb.sv`
- `sim/program_load/unified_relay_broadcast_tb.sv`

`sim/miu/filelist_system.f` 通过 `-f rtl/filelist_product.f` 继承新顺序；已编译验证，与 HEAD 最终无字节差异，不计入修改清单。

**删除**：
- `rtl/integration/lpu_product_program_relay.sv`
- `rtl/miu/lpu_idma_engine.sv`
- `rtl/miu/lpu_miu_icu_target.sv`
- `rtl/miu/lpu_miu_imem_pair.sv`
- `rtl/miu/lpu_miu_local_program.sv`
- `rtl/program_load/lpu_program_axi_read.sv`
- `rtl/program_load/lpu_program_control_system.sv`
- `rtl/program_load/lpu_program_epoch_control.sv`
- `rtl/program_load/lpu_program_load_distributor.sv`
- `rtl/program_load/lpu_program_load_elastic_stage.sv`
- `rtl/program_load/lpu_program_load_pkg.sv`
- `rtl/program_load/lpu_program_load_segment.sv`
- `rtl/program_load/lpu_program_load_subsystem.sv`
- `rtl/program_load/lpu_program_loader.sv`
- `rtl/program_load/lpu_program_prime_window.sv`
- `sim/program_load/filelist_legacy_units.f`
- `sim/program_load/program_axi_read_tb.sv`
- `sim/program_load/program_control_sizing_tb.sv`
- `sim/program_load/program_epoch_tb.sv`
- `sim/program_load/program_route_tb.sv`
- `sim/program_load/program_transport_tb.sv`
- `sim/program_load/unified_skew_commit_tb.sv`
- `sim/program_load/vxm_descriptor_tb.sv`

## 回归中查出的边界

- 中间版本在第二段入口只给出 `missing instruction execution`，日志不足以区分计数初始化和段次。改成显式初始化、记录段次/实发数，分别核对 START 次数、每条真实指令的物理发射沿，以及两段各 96 个 context；不以第二个门铃或 CQ 计数代替执行结果。
- 周期 0 发出的 MXM 参数装载指令、周期 2 发出的 SXM 指令都可能早于同时从芯片边缘输入的操作数。测试必须按实际 SR 路径提前供数。本轮未移动产品日历或修改计算金值。另把共享 FU/SR 执行错纳入粘滞首错，避免故障和成功 DONE 同时发布。
- 原来段复位直接送入整个 VXM 执行 slice，包括保存 LUT 输入下界、段宽和 configured 位的寄存器；即使系数 SRAM 保留，第二段也会失去 LUT 配置。现在全芯片复位仍清 LUT 配置，段复位只清暂态发射与执行状态。用第二段不重写 LUT 的 RECIP 数值检验，不能只读第一段系数宣布通过。
- W3 中同一 D 通道先做普通 STORE，再把后台权重写回另一 DDR 区间。原 TB 把第一个 STORE 的粘滞完成位与通道此后**所有** AW/B 比较，第二个合法 AW 会造成假失败。现在按实发 AW 地址与物理口/AXI ID 归属 B，持续检查第一个 STORE；第二个 STORE 另设事件 49，检查第二段全部原生退休、全部 B 和写回字节。三平面用例在观测到 FU 运行和第一笔真实权重写后才提交 P 环，不把 START 到达当作权重已在搬运。
- 静态检查的 Python 环境需要 `pyslang`；本机把 wheel 及其 `nanobind-backend` 依赖装到本轮 D 盘缓存，不修改仓库依赖或用户全局 Python。

## 验证结果

运行记录在 `D:\LPU-scratch\bparallel_1796812608553`。下表区分静态展开、语法编译和实际仿真；工作树散列不匹配的旧快照不计作当前通过。

| 检查 | 实际结果 |
|---|---|
| 当前 RTL 定义与清单 | 237 个 module/package 标识符，重名 0；产品与 ICU 清单的 51 个 ICU 文件同序。 |
| 所有指定 filelist | 四份 filelist 按序实际 `xvlog` 编译；最终记录 `compile_retire/attempt1/0..3`，四项 0 errors、整组退出码 0。 |
| 静态展开 | `static_retire/manifest.json` 48/48 成功，171 份输入散列核对一致；保留的 Triangle/QCTL 等 6 个历史根也通过静态绑定。 |
| Relay 与字节路径 | M=4/6/8 实际通过；每链堵塞容量 14 条、时序保序，M4 并发两条链，M6/8 并发四条。非对齐跨页搬运分别核对 4,344 / 8,688 / 8,688 B，有首错及不发 AR 断言。 |
| 长镜像 | W1：LPU16/M4 两链两段共 384 次实发，首段 5,188 B/325 拍；LPU32/M6 四链两段共 768 次实发，首段 10,376 B/337 拍。均为相同最终产品 RTL。最终 RTL 与 TB 散列均一致的日志分别为 `miu-weight-20261209-202955-420085/W1`、`miu-weight-20261209-205844-780995/W1` 下的 `attempt1/run.log`。 |
| VXM 跨段 | LPU16/M4 `FU_LOCAL`：第二段未重写静态 LUT，FP16 RECIP(2) 逐 lane 得到 0.5；LPU32/M6 复测八队列、全 32 lane LUT 配置及第二段 RECIP 同样通过。该次产品 RTL 散列一致。`miu-weight-20261209-202955-420085/FU_LOCAL/attempt1/run.log`。 |
| SXM 与 MEM 对角线 | `sxm.log` 中 T=2/4/8 各四项，加上非法对角线拒绝，共 13 项 XSim 均通过；分清该批次的输入散列和后续精简依赖清单的复跑。 |
| 原生端到端数值 | `native_chain_tb` 的普通模式与 `+STREAM_MXM` 在最终 RTL 上均通过：CSR/DDR → 五条 MXM 队列 → SXM → 中央 VXM → 对侧 SRF。外部整图镜像不是该用例。 |
| 独立 QoS | M8，K=3/5/6/7，折叠/非折叠共八组分口检查通过。AUTO 模式检查积压上升进入 BOOT、有 wait 不提前降档、积压消除恢复 STEADY；1000 拍 D 端阻塞时 I 保底口返回 990 beat（无阻塞基线 618 beat），两次抢回均 2 拍。`miu-weight-20261209-190723-184890`。 |
| 产品 D/QCTL/Peer | W4：M4/T2、M6/T4 分别核对 4,608 B、9,216 B 权重；两档 P_PLANE 均读取 4 个本地描述符、收发各 3 帧并检查错误事件。M4/T2 的 QCTL 确认事件 40、回执 48、代次 9；FU_DIAG 检查 32 B 及两侧边界。 |
| 产品参数覆盖 | `top_profile_tb` 的 M=4/6/8 × T=2/4 共六项均在最终 RTL 上实际运行成功，检查两侧末 tile 的真实 SR 路径与几何推导；该测试使用精简列数，不据此推断满尺寸带宽。 |
| 两段程序 + 权重 + 写回 | M6/T4 W3 通过：包含普通 LOAD/STORE、后台权重及两次全局启动；DDR 实读 83,968 B、实写 61,440 B，32 笔指令 AR→RLAST 的 P95/P99 为 332/345 拍。逐字节核对普通输出及第二次权重写回。`miu-weight-20261209-185624-232377/W3/attempt1/run.log`。 |

**同一产品顶层的三平面实测**：`w3_peer_retire/attempt1/run.log` 同时出现 `PEER_MIX_CHECKED` 和 W3 整段 PASS。M6/T4 在首段运行的 182 拍观察窗内有 46 次后台权重提交；Peer 从第一帧接收到最后一帧发送期间有 36 次提交，Peer 实际收/发各 3 帧，校验帧内容、TCM 描述符和事件。随后第二段四链均实发至 192 次/链，DDR 权重和普通数据写回逐字节通过。这里用的是同芯片对外端口的 Peer 激励，不能把它称为两个芯片整图验证。

本轮扫描区分可执行依赖与历史出处：`rtl/`、仿真源、filelist 和构建脚本不再引用退役源；旧版报告及 RTL Explorer 架构图的证据路径仍然可以搜到旧目录。Explorer 的硬编码图不是本次顶层的验收依据，没有把它改写为未验证的新连线。

带有 `changed_inputs` 的旧结果不能签作当前源；额外展开原因包括初版漏引用、TB 改用显式段次/提前供应 SR 数据、增加运行故障归集，以及分开核对两笔 STORE 的 AW/B。最终统计按实际运行日志而不是计划矩阵计算。

## 最终核账（2026-12-09）

从本轮 D 盘各次运行的参数、源码清单、快照键、XSim 输出和全机队列退出码重新聚合，见 [完整证据索引](file:///D:/LPU-scratch/bparallel_1796812608553/evidence.json)。每一行可以在对应 `attempt1/run.log` 核对；展开失败看 `elab.log`。

| 统计口径 | 实数 |
|---|---:|
| 最终 RTL **和 TB** 有效证据：逻辑用例 / 顶层与参数配置 / 实际新展开 | **45 / 32 / 32** |
| 最终输入散列相同的成功运行（含重复复验） | 49 |
| 含调试版本：成功运行 / 失败尝试 / 尚在运行 | 75 / 6 / 0 |
| 含调试版本：全部展开尝试 / 生成的不同有效快照 | 60 / 59 |

六次早期失败均保留：一次初版展开失败、三次 FU/时间或计数边界失败、两次混合场景失败（Peer 先于后台权重、后续 STORE 被误计入前一笔）。同名用例均有最终源码上的通过记录。普通 native 与 STREAM_MXM 实跑两次，复用了同一快照 `2341a922…`。LPU32 的 BG_PAR/EXP_PAR 两项均实测同时两上下文，41/41 向量退休、错误计数 0。未运行完整 VCS 产品矩阵、编译器整图、综合或 STA；不据此签核物理频率或 DDR 满带宽。
