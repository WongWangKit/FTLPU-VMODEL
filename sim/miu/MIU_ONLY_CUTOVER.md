# MIU 唯一产品通路切换（2026-12-09）

> 这是上一轮切换的历史记录。本文提到的单 AXI 单元清单和异步 I-plane 入口不再是现行产品接口；当前入口、用例和结果见 [B-Parallel 集成报告](../../docs/B_PARALLEL_MIU_INTEGRATION.md)。

正式树 `C:\Users\huazh\Desktop\LPU\lpu_src\FTLPU-VMODEL`，分支 `main`，起点 `ef00bda18403b7169b0a7ea2236f09b5f1fafc05`。本文区分现行产品、独立模块测试和历史用例。运行目录在 D 盘，本轮不暂存、不提交、不推送。原有 SXM Macro 前端的未提交修改与这次接线共同组成被验证的工作树，不能只取 HEAD 重跑。

## 接口及启动契约

|对象|当前使用方式|
|---|---|
|外存和控制|产品只暴露 MIU 多 AXI 主口和 MIU AXI-Lite CSR。删除经典共享 AXI、data DMA/expert 描述符及 program_command_write 等端口、旧 loader、relay、epoch 和 Transport 仲裁实例。物理 TCM 的 P 环取描述符、LUT 静态配置、bank/SR 租约、QCTL 和 Peer 线端口继续存在。|
|MEM/MXM|I 环保持按半球解码；每 bank / 每 MXM 队列仍用原有 slot/PRIME/ARM 与物理排空边界。未把这些双槽退化为 SXM/VXM 的单槽。|
|SXM|每半球一个 `lpu_miu_local_program`。kind=5 是 T，kind=6 是 P，queue_id=0。该半球的 I 通道直写各自的 96-bit 本地 iMEM；不是从另一侧透传。T 是当前局部 8×8 转置阵列，完整对角重排中的 DiagonalRead/DiagonalWrite 属于 MEM；未恢复已淘汰的全幅转置编码。|
|VXM|同一实现的八队列实例位于顶层，只响应东半球 I 口 kind=4、queue_id=0…7；西半球相同目标不命中。执行和 LUT 仍是同一中央 VXM。LUT 由静态广播口配置，不经 I 环当作指令写。|
|单槽写入与运行|每队列 LOAD(slot=0, fmt128=0, words>0) → 连续 WRITE → SEAL → PRIME；一拍载两个 96-bit 字时，完成第二次本地写才向 IDMA 回 ready。组内所有已装载成员都 PRIME 且真实前缀就绪，向其中一个成员 ARM，组从周期 0 启动。运行中拒绝覆盖；待队列及执行流水排空才清前端，下一个段可重用 SRAM，清前端不清静态 LUT。LOAD 边界、写地址、归属 lane 和长度均检查；没有给本地 FU 虚构第二槽。|
|Peer|本地 TCM → P-ring → ring-only endpoint → 选定半球的单客户 `u_peer_wave` → 真 MEM/SRF。Peer lane 和 5-bit fabric stream 分开传递；D 环继续使用多客户 `multi_wave`。冲突 bank 或 SR 须等待，不能挪用在途波或正在保护的权重页。RECV 退休与 credit 依据 MEM 返回；SEND 携带真实读出数据。不是把 Peer 描述符转发到 DDR。|
|复位|CSR 0x4 在无 ARM 时读 4（AUTO_MODE），有 ARM 时读 0（STEADY）。AUTO 的初始 D:I 配额仍是 STEADY；I 积压/等待可临时切到 BOOT，需求消失后回落。不能根据复位配额反推 MODE 仍为 STEADY。|

## 哪些文件属于本轮

以下路径相对 VMODEL 根。文件名前缀相同的条目用花括号合并。

- 产品连接：`rtl/lpu_top.sv`、`rtl/core/lpu_hemisphere.sv`、`rtl/mem/lpu_mem_subsystem.sv`、`rtl/integration/lpu_peer_subsystem.sv`。
- MIU / FU：新增 `rtl/miu/lpu_miu_local_program.sv`；修改 `rtl/miu/{lpu_miu_csr,lpu_miu_native_port,lpu_miu_wave_bank}.sv`、`rtl/icu/icu_vxm/lpu_vxm_subsystem.sv`；在原来已未跟踪的 `rtl/icu/icu_sxm/lpu_sxm_subsystem.sv` 上补了按队列清前端。之前开发的 SXM iMEM/fetch/decoder/scheduler、本地前端、已有旧 SXM 文件删除及其测试不计作本轮从零实现。
- 产品清单：`rtl/filelist_product.f`、`sim/filelist.f`、`sim/filelist_program_integrated.f` 三份保持相同顺序；`sim/miu/filelist.f` 移走旧 weight schedule；`sim/miu/filelist_system.f` 原样嵌套更新后的产品清单。
- 删除的经典孤儿：`rtl/dma_native/lpu_transport_native_router.sv`、`rtl/integration/{lpu_transport_control,lpu_peer_program}.sv`、`rtl/program_load/{lpu_program_config_fifo,lpu_program_word_fifo,lpu_program_reassembler}.sv`。核对 HDL、清单和测试，本组无保留 RTL/TB 消费者；架构浏览器中仍有旧资料提及这些历史名字。
- 保留 `rtl/dma_native/{lpu_dma_data_channel,lpu_dma_expert_loader,lpu_dma_weight_window}.sv`，分别为 MIU mover、expert scanner、weight window 的实际依赖。旧 shared_axi、return_order、mem_wave、weight_schedule_port、分布 relay、epoch、admission/arbiter 等仍有独测或被独测覆盖的下游；从产品清单/层级移除，不以删文件代替删通路。
- 运行与验证：`sim/miu/{miu_qos_tb.sv,miu_system_tb.sv,run_weight_xsim.py,run_vcs.py,static_check.py,README.md}`，新增 `sim/miu/{compile_manifests_xsim.py,MIU_ONLY_CUTOVER.md}`、`sim/program_load/filelist_legacy_units.f`；更新 `sim/program_load/run.py` 区分旧产品入口与仍可独立编译的单元。现行 VCS 产品矩阵不再调度历史 P0/DPI、经典 v41 或单 AXI 系统用例；旧版 runner 与原日志判据可在上述起点版本复现。未删除这些 TB 中的断言。
- 命名整理：`rtl/icu/filelist_icu.f`、`rtl/icu/{lpu_qctl_pkg,lpu_qctl_fabric}.sv`、`rtl/icu/icu_qctl/lpu_qctl_event_buffer.sv`、`rtl/icu/icu_mem/lpu_mem_subsystem.sv`、`rtl/icu/icu_program_load/lpu_program_load_pkg.sv`、`rtl/icu/icu_program_distribute/lpu_program_distribute_system.sv`。独立层的符号依次为 `lpu_legacy_qctl_pkg`、`lpu_legacy_qctl_fabric`、`lpu_icu_static_event_buffer`、`lpu_icu_mem_subsystem`、`lpu_icu_program_load_pkg`，不再由编译顺序决定绑定哪个接口。产品名称不变。
- 独立 ICU MEM 的额外静态展开暴露了原版本已有的两处接口问题：父模块连接了 adapter 不存在、也不参与故障判定的 `command_unsupported_o`，且用 65536 行默认值索引 15-bit 原生地址。仅在 `rtl/icu/icu_mem/lpu_mem_subsystem.sv` 去掉无消费者引脚并按存储实现选缺省深度（native 32768，旧抽象 SRAM 仍 65536，显式非零覆盖不变）；不影响产品 `rtl/mem/lpu_mem_subsystem.sv` 的几何。新增 `sim/miu/check_historical_roots.py` 用各自依赖静态展开独立入口。
- SXM 历史基线：改 `rtl/sxm_native/test/triangle_20261109/README.md`，新增同目录 `baseline.f`。删 `baseline/sxm_{command_decode,permute_engine,slice,transpose_control_column,transpose_result_buffer_array,transpose_superlane_leaf}.sv`（与上层文件逐字节相同）、删 `rtl/sxm_native/sxm_row_core.sv`（唯一副本保留在 baseline，原历史仿真/综合脚本不改）。改 `baseline/sxm_{compat_decode,compat_engine,compatible_core}.sv`：前两份与现行实现有真实逻辑差异，保留旧逻辑、加 `sxm_20261109_` 名字并修父模块引用。三份 `sim/filelist_mem_srf_sxm_{existing_workload,roundtrip,turnaround}.f` 和 `sim/sxm_writetap/reference_scripts/20261110_pause/build_shared_frontend.py` 改用唯一 row_core。
- 仓外历史交接：直接拼接旧 `rtl/sxm_native/sxm_row_core.sv` 的 `learn/sxm_{instruction_flow_20261105/scripts/build_trace,l3_compat_20261104/scripts/wire_shell,l4_l5_20261104/scripts/extend_ports,l4_l5_20261104/scripts/run_block,l4_l5_20261104/scripts/run_vxm,panels_ownership_20261104/scripts/audit_storage,shift_ab_20261104/scripts/run_sim,writetap_implementation_20261109/scripts/build_shared_frontend}.py` 如需对当前树重跑，路径替换为 `rtl/sxm_native/test/triangle_20261109/baseline/sxm_row_core.sv`。这些脚本本轮未改；重放旧测量可使用历史 revision。无需改 `learn/sxm_triangle_wide_20261109` 的 baseline 行核路径。

## sim/program_load 原用例影响清单

下表用文件主名表示 `sim/program_load/<名>_tb.sv`。**场景替代不代表逐条迁移了旧断言**。叶级用例保留不代表此次运行了所有旧用例。

|类别|文件主名|现状 / 替代|
|---|---|---|
|实例化旧顶层|program_system、native_chain、top_profile、shared_dma_system；peer_pair_system 包上一个 shared_dma_system|在旧 revision 回放；对现产品分别以 W1 / FU_LOCAL / FU_DIAG / QCTL、static_check、MIU 的 D/weight/P 场景验收。旧全部 profile、整链、v41 loader、DPI 的断言未逐一迁移。|
|实例化旧半球/MEM|hemisphere_bypass、unified_skew_commit、program_mem_subsystem|前两者测试 relay/bypass/旧 start gate；后者用经典本地写口。新 I 环启动和执行由 W1、FU_LOCAL、FU_DIAG 覆盖；旧 relay 精确拍关系没有新产品等价物。|
|仅适用于旧链路，保留历史独测|dma_order、program_axi_read、program_control_sizing、program_dma_sizing、program_epoch、program_route、program_transport、unified_relay_broadcast、unified_shared_axi_contention、vxm_descriptor|需要旧单元的编译命令可在产品清单之后追加 `sim/program_load/filelist_legacy_units.f`。不能拿这些测试的 PASS 证明顶层仍有单 AXI。|
|不依赖被拆顶层端口，保留|mem_diag_contract、mem_diag_reject、mem_macro_flow、mem_packed_rows、mxm_vector_column、program_eventslots、program_frontends、program_mem_native、program_prime_window、program_qctl、sxm_fifo_contract、sxm_macro_long、sxm_macro_stream、unified_mem_load_edges、unified_mem_prefix、unified_mxm_five、unified_mxm_long、unified_qctl_bounds、unified_qctl_packet、unified_qctl_phase、unified_raw_decode、unified_sram_r1、unified_vxm_eight、unified_vxm_fp16|原叶级数值/协议断言有独立意义。涉及旧版本、输入 fixture 或新 SXM 变更时，以各自测试说明为准；本次产品路径验收另列。|

## 本次实测与失败归因

D 盘证据根：`D:\LPU-scratch\miu-only-20261209`。其中 `execution-evidence.json` 逐次记录 case、参数、标记、日志、快照键、该次是否新展开及输入与交付树的差异。下表是具体验收范围，不把 Linux `--acceptance --plan` 中的 210 个计划运行记为实跑。

**快照和资源记账：**18 个不同的用例/参数组合全部有与交付源码及 TB 哈希一致的 PASS，只使用 5 种最终展开配置。计入开发中间版本共执行 38 次用例，15 个不同内容键、15 次实际 xelab；同一键没有重复展开。额外键来自产品接线、checker 与用例变化以及 ARM/几何配置变化，不是逐 CASE 重建。四次中间功能失败保留在逐次记录中；全机共享队列串行放行，本批没有因超载被退回。两个手工诊断入口不计入这 38 次（一个命令行解析失败，一个非调试快照无可读探针，均未作行为判据）。xvlog 将实际清单按 -f 递归顺序写入各次 ordered.prj，再用独立 scratch 工作库编译。

|场景|实测（XSim 2023.2，除非注明）|日志目录（相对 D:\LPU-scratch）|
|---|---|---|
|全 RTL 名字/产品编译|250 个唯一 module/package；rtl 下零 MIU_MODE。三份主清单有序相同；产品和系统两份真实清单经 xvlog，退出码均为 0。记录的源哈希与交付树相符。|miu-only-20261209/final-product-gate/attempt1、miu-only-20261209/accepted-system-gate/attempt1|
|参数层级（静态）|pyslang 的 M=4/6/8、T=2/4、ARM=0/1，按矩阵覆盖的 48 个不同顶层/配置全部成功；导出的树清单在 rtl-inventory.json。编译有 warning，不宣称零 warning。|miu-only-20261209/accepted-static/manifest.json|
|历史入口（静态）|同名定义分开后，冻结 SXM full core、独立 ICU MEM、两个 QCTL fabric、独立静态 event buffer、program_transport_tb、program_eventslots_tb 共 7 个根均可展开。历史 baseline 和旧单元补充清单另过 xvlog。不是 7 个行为仿真。|miu-only-20261209/ref-final/result.json、miu-manifests-20261209-144024-741622|
|复位/借用|M4/T2：真实 AXI-Lite 读 MODE。ARM=0 时高积压提升 I 配额、有等待时不提前回落、低积压且无等待回 STEADY 配额；ARM=1 保持 STEADY。HOL 的 D 消费端冻结 1000 拍，I 在 2 拍收回物理口；BALANCE K=3 的折叠条带各健康口 256 beat，隔离口 0。|miu-weight-20261209-143928-395443/HOL（ARM=1）、miu-weight-20261209-144046-604631/BALANCE、miu-weight-20261209-151047-089561/HOL（ARM=0）|
|MEM/MXM、Peer|W1：两个 MEM/MXM 镜像段、运行期影子写、翻槽首发/末发；P_PLANE：TCM 4 个描述符，收/发各 3 个向量，收信用 3，检查隔离错误时无额外 DDR 流量。这是单片端点转写/回读，不是双片链路测试。|miu-weight-20261209-144651-144457/{W1,P_PLANE}/attempt1/run.log|
|SXM / VXM|FU_LOCAL：真实 DDR I 环在半球写 T/P，在中央写八队列。逐 tile 检查配对两路的转置与旋转；两次八队列齐发各在本地第 12 拍。重装第二段前不重写 LUT。输入正常 1.0 的链从 RECIP 表读到刻意写入的 0.5；并行链输入 +Inf，直接输出 +0。两个配置都用了 73 个 I 环描述符，M4/T2、M6/T4 分别核对 32 / 64 个 64-bit SR 输出段及每 tile/lane 的 LUT 留存。|miu-weight-20261209-145647-900189/FU_LOCAL、miu-weight-20261209-150615-739160/FU_LOCAL|
|对角闭环|FU_DIAG：DMA 写入可区分行/tile/字节的源页与初值页，I 环实际执行 MEM DiagonalRead → SR → SXM Rotate → MEM DiagonalWrite，再经 D 环 STORE 回读。M4/T2、M6/T4 分别逐字节核对 32 / 128 B（含非对角位置原值），各查页外 2 B。|miu-weight-20261209-144651-144457/FU_DIAG、miu-weight-20261209-144705-120370/FU_DIAG|
|LUT 负例|让两条镜像物理链在同一 lane 同一拍都 lookup 同一 function bank，要求看到实际 lane 接口冲突及 VXM fault。没有增加读口或改变运算 RTL 来掩盖冲突。|miu-weight-20261209-144651-144457/FU_LUT_COLLISION/attempt1/run.log|
|权重|miu_weight_parallel_tb 全部 7 项：BG_PAR、BG_EXPIRE、EXP_PAR、EXP_CROSS、EXP_SERIAL、EXP_BAD、EXP_RERR。其 MEM 末端为延迟夹具。另在真实产品顶层 W4_PAR 撤去较老 stream 的许可，年轻段先退休 41 个向量，较老段 0、此时 CQ=0；恢复许可后 DDR 回读 1312 B。|miu-weight-20261209-143312-474826、miu-weight-20261209-151047-089561/W4_PAR|

**保留的失败证据：**
1. 首次 FU_LOCAL 在 691 ns 报“swap acknowledgement without physical flip”。断言只观察指定 MEM bank/MXM queue，却比较了该 I 通道上的任意 ARM（包括单槽 SXM）。将观察条件限定为对应目标；W1 原来的真翻槽和发射断言仍在。见 `miu-weight-20261209-142137-259755/FU_LOCAL/attempt1/run.log`。
2. 双链全用立即数 1.0 时的 RECIP 不是合法的双读测试（旧日志 `miu-weight-20261209-143924-477630/FU_LOCAL`）。后续独立负例要求两个相同 bank/lane 的 lookup 触发冲突，正例给另一链 +Inf，真实 SRAM 只需一读。第一版正例将第二个头的输入错放 W8/W9，出现已 Execute 但第二段无输出（两档见 `144651-144457`、`144705-120370` 下的 FU_LOCAL）。产品实现中 head_stage=2×block、输入编号=4×block，因此 stage 8 应读 W16/W17；现在还在 ARM 前断言 VXM 看到四路有效 MEM 数据，且使读源覆盖整个装载和执行窗口。修的是用例，未放松数值或 fault 判据。
3. 旧 ICU 额外根的第一次展开还缺宿主侧提供的 QCTL/MEM adapter 源；补齐后分离出上述真实的历史端口和行地址问题。原日志在 `miu-only-20261209/{legacy-elab,legacy-elab-deps}`；最终判据在 `ref-final`。无调试快照的 Tcl 探针未取得内部对象，不作为时序或通过证据。

本轮是局部 RTL 功能回归及静态展开。未运行全套 VCS 矩阵、综合/STA、所有旧 program_load 行为用例或历史仓外脚本；SXM/VXM 数值场景使用东半球加载与计算，西半球对称前端纳入静态展开。未对所有 AXI 口数的运行时拥塞作保证。

## 重跑

在本机正式 VMODEL 根运行；Vivado 2023.2 的 bin 在 PATH。Windows XSim 入口经项目共用的全机 Job Object 队列、负载检测与内容散列快照缓存。每个运行期 CASE 有独立 attempt 目录。静态检查用 pyslang，`--out` 和调度日志目录须为新目录。

```powershell
python -B sim/miu/compile_manifests_xsim.py
python -B ../../learn/common/lpu_single_job.py D:/LPU-scratch/new-static-job python -B sim/miu/static_check.py --out D:/LPU-scratch/new-static
python -B sim/miu/run_weight_xsim.py --m 4 --t 2 --cases FU_LOCAL,FU_LUT_COLLISION,FU_DIAG,P_PLANE,W1,W4_PAR,HOL,BALANCE
python -B sim/miu/run_weight_xsim.py --m 4 --t 2 --arm 1 --cases HOL
python -B sim/miu/run_weight_xsim.py --m 4 --t 2
python -B ../../learn/common/lpu_single_job.py D:/LPU-scratch/new-ref-job python -B sim/miu/check_historical_roots.py --out D:/LPU-scratch/new-ref
```
