# MXM 五队列收口与 VXM compat 解耦

工作树：`C:\Users\huazh\Desktop\LPU\lpu_src\FTLPU-VMODEL`  
分支：`integration/unified-icu-v1-20261202`；HEAD：`4fcd327b9447b917854177850cf65cd4913e211b`。本次为未暂存修改；不切分支，不建 worktree，不提交、不推送、不综合。

## 产品契约

| 接口 | 最终路径 / 行为 |
|---|---|
| packed MXM | 每个活动 MXM 的 Load、Param Load、Dequant、Compute、Backend 各自有 iMEM、取指和本地日历。Macro 指令编码、译码与调度来自 `cd89106:rtl/icu/icu_mxm/`，保留 `ba44b5d` 对首批可安全补充时刻的计算；不等待整段解码完毕才 START。 |
| 装载 / 时间 | 产品 Loader 的 Param Load / Backend 线上编号与 ICU 内部 target 编号在半球入口映射。旧 native 镜像可以按原有“命令字、时间字”写入同一块队列 SRAM。一份镜像不允许混合两种编码。到本地发射拍才把命令送入执行核；不保留提前两拍的 Timed Queue。 |
| 执行侧 | `lpu_hemisphere → lpu_mxm_native_stream → lpu_mxm_core` 同一条路径。MIU 模式仍由私有双槽及其事件/安全边界控制装载；其 active slot 也进入正式的五队列 macro 解码与发射。未修改 MIU 协议。 |
| VXM | 中央 compat 命令及其时间字进入独立 124 位事件存储（90 位命令、32 位本地拍号、2 位操作），使用 VXM 自身读头和公共 `lpu_sram`。空队列、PRIME 后可见拍、连续发射、暂停、错过期限和拒收分别判定；Raw96 八路与 FP 运算单元未改。 |
| 范围边界 | MEM、SXM、QCTL、数据 DMA、Peer 的产品实现均不在本轮修改范围。五队列 DEV 独立子系统仍属 ICU 专用 filelist，其它独立算术单元若仍有单测则列在测试专用 filelist；不把测试专用的旧算术单元接回产品。 |

## 测试适配

- **unified_mxm_long** 直接实例化产品私有前端；用真实 iMEM 读请求、首个安全前缀、首末发射与本地暂停检查代替通用 wrapper 的层次探针。测试镜像包含 160 个真实字。
- **unified_mxm_five**：五份独立 packed 单例镜像直接进入五个正式私有前端，检查四路同拍、第五路局部暂停后恢复以及全部五个实际指令字。
- **program_frontends** 把仅验证三队列提前两拍入 Timed Queue 的断言替换为五队列接口上的精确目标拍、指令内容、背靠背、暂停及末项排空；覆盖短段与流式段。**mxm_vector_column** 检查正式 LOAD 的两种模式与合法重复；已移除的“列索引递增”字段以负例检查拒绝。
- **native_chain** 保留 SRAM、逐拍有效掩码、每 lane BF16 和顶层相反边界读数。默认链把旧三角网络重排替换为真实 DDR Macro96 ROT 指令：平移一整个 tile，tile 内八个 lane 不交换。原生/packed MXM 仍应发射相同命令。额外的 FIFO transpose + MEM 对角读是另一项测试，不替代整链。
- **program_system**：用真实 PARAM_LOAD 代替旧 scalar AccumulatorRead，三次重新读取 DDR 镜像、实际检查每行八个 lane 的 scale/zero；QCTL 针对 PARAM 队列编号 220。合法 MEM 镜像和旧 bit 30 跨域合同分别执行（`+MEM_HOP3` 保留原负荷，未放宽 MEM 判错）。
- **shared_dma_system / unified_skew_commit**：清掉已删除的顶层参数，探针改为实际 RAM 写、MXM core 返回和确认边沿。**top_profile / unified_qctl_phase / unified_vxm_fp16 / unified_vxm_eight**：沿用工作树内的既有用例，本轮未改其断言与黄金数据。新增 **unified_vxm_compat** 单独证明 compat 入口；Raw96 测试本身不覆盖该入口。
- **VXM LOG**：专用编译清单移除 MXM 依赖；必须提供原始向量与 LUT 文件。**rtlexplorer** 只修正服务器的源码证据位置，不重写历史快照或覆盖其他工作中的图谱。

## 验证证据

所有原始运行记录在 `D:/LPU-scratch/mxm_five_vxm_20261205_1796451195957`；同目录每个 `<用例>/attemptN` 中分别保留实际命令、源散列、快照键、编译/展开日志及 XSim 输出。以下命令从正式仓根目录运行，自动区别本次最终源码和中间版本。注意：单纯出现 `$finish` 不算通过；失败记录不从统计中剔除。

```powershell
python -B sim/program_load/check_mxm_ownership.py
python -B sim/program_load/mxm_regression_results.py 'D:/LPU-scratch/mxm_five_vxm_20261205_1796451195957'
```

**安全前缀的实测边沿**：产品路径在物理第 197 拍已请求 13/160 个字时便满足 START；首条指令在物理第 239 拍、本地拍 41 发射，第 484 条在本地拍 15497 发射。用例另外核对全部 160 个请求地址和期间 19 个物理拍的局部暂停。

**VXM 对拍对照**：同组事件刺激分别运行在 `4fcd327` 的旧入口（`compat_reference`）和新日历上。对比 PRIME 后第 3 拍、八条连续事件、停钟保持、重复拍号与目标拍拒收。Raw96 另用原始数值夹具验证，不把其结果当作 compat 的替代证据。

**口径与未通过项**：

- 合法 MEM/Param Load 页在普通、长段和 QCTL 同相等待三种场景均完成三次 DDR 装载；每次实际发射 PARAM_LOAD 后检查四行共 32 个 lane 的 scale/zero。原样恢复银行 1 控制字 bit 30（`+MEM_HOP3`）时，物理拍 175、调度拍 0 报 `fault=18`。正式 ICU MEM 调度器把 `context_instruction_i[30:28] != 0` 当作非法；不能把不含 bit 30 的正例当作修复该契约。本轮未改 MEM。
- Raw96 八队列写 SR 的三次重复通过。尾部改写反馈槽时，旧反馈有效且没有被消费（`old_feedback=ff, consumed=0`）；墙钟 82、本地拍 50 出现执行核错误，队列及 bundle 均无错。V2 历史报告保留了相同首错。未改 VXM 运算/反馈网络。
- 新旧 VXM compat 的专门对拍均通过，FP16 测试加载三个原始输入文件、核对 16 个数值。首次缺少这些文件的尝试不作功能结论。VXM LOG 的原始语义标记为 `VXM_LOG TEST_PASS`。
- 五份清单均无缺失项和重复声明；扫描整个 `rtl/` 得 34 个不同的 MXM module/package。所有可编译 RTL/TB/filelist 无旧 Timed Queue、选择参数或通用 slice 前端引用。RTL Explorer 的历史静态快照/图谱未随源码重写。对涉改 Explorer 路径的两个测试集：更改前、后同为 35/49，失败名称完全相同；前端构建成功。这些结果不纳入 RTL 仿真计数。

## 最终工作树回归结果（2026-12-05）

**24 个不同的功能用例，22 通过，2 失败；16 个展开配置，实际展开 16 次。** 每个最终配置只展开一次。用例按快照、运行参数和输入去重，早期相同的 LOG 向量运行不重复计数。两份产品/集成清单另外独立执行 xvlog，分别分析 152 个文件，退出码均为 0，无重定义。日志见 `compile_filelist_product`、`compile_filelist_program_integrated`。

| 测试台 | 参数 / 场景 | 判定 | 原始日志（相对于 D 盘证据目录） |
|---|---|---|---|
| mxm_vector_column_tb | 默认 | **PASS** | `column/attempt1/run.log` |
| VXM 旧定时事件队列（历史用例，现已退休） | 默认 | **PASS** | `compat_final/attempt1/run.log` |
| unified_vxm_eight_tb | 默认 | **FAIL** | `eight_feedback_final/attempt1/run.log` |
| unified_vxm_eight_tb | `TAIL_TO_SR` | **PASS** | `eight_sr/attempt1/run.log` |
| native_chain_tb | `SXM_FIFO`、`SXM_DIAGONAL` | **PASS** | `fifo_diagonal/attempt1/run.log` |
| unified_mxm_five_tb | 默认 | **PASS** | `five_final/attempt1/run.log` |
| unified_vxm_fp16_tb | 默认 | **PASS** | `fp16_fixtures/attempt1/run.log` |
| program_frontends_tb | 默认 | **PASS** | `frontend_final/attempt1/run.log` |
| program_frontends_tb | `CASE=1` | **PASS** | `frontend_long_final/attempt1/run.log` |
| program_system_tb | `MEM_HOP3` | **FAIL** | `hop3_diag/attempt1/run.log` |
| lpu_vxm_log_tb | 默认 | **PASS** | `log_final/attempt1/run.log` |
| native_chain_tb | `MACRO_MXM` | **PASS** | `macro/attempt1/run.log` |
| native_chain_tb | `MACRO_MXM`、`STREAM_MXM` | **PASS** | `macro_stream/attempt1/run.log` |
| miu_system_tb | `M=4`、`T=2`、`ARM=0`、`CASE=W1` | **PASS** | `miu_w1/attempt1/run.log` |
| native_chain_tb | 默认 | **PASS** | `native_final/attempt1/run.log` |
| program_system_tb | `PHASE_TEST=1` | **PASS** | `phase_system/attempt1/run.log` |
| unified_mxm_long_tb | 默认 | **PASS** | `prefix_final/attempt1/run.log` |
| top_profile_tb | 默认 | **PASS** | `profile/attempt1/run.log` |
| unified_qctl_phase_tb | 默认 | **PASS** | `qctl_final/attempt1/run.log` |
| shared_dma_system_tb | `CASE=0`、`GOLD=gold32.hex` | **PASS** | `shared_final/attempt1/run.log` |
| unified_skew_commit_tb | 默认 | **PASS** | `skew_final/attempt1/run.log` |
| program_system_tb | `CASE=2` | **PASS** | `stale_directory/attempt1/run.log` |
| program_system_tb | 默认 | **PASS** | `system_final/attempt1/run.log` |
| program_system_tb | `CASE=1` | **PASS** | `system_long/attempt1/run.log` |

**工程总账**：含初次缺少 FP16 输入的运行、首次缺少 MIU 顶层绑定的展开失败、修改前的源码、历史兼容入口的对拍，以及按正确 marker 复用快照再跑的 LOG 用例，总计 36 次 XSim 运行、27 种源码/参数配置、27 次展开尝试。总账不是最终通过率。

## 文件清单

路径相对于上面的绝对工作树。未跟踪的 `rtl/core/lpu_hemisphere.sv` 在本轮开始时已存在，列为**修改**。导出的两个仿真清单由现有生成脚本生成；其他会话已有改动不计入清单。

### 修改已有文件（20）

- `rtl/core/lpu_hemisphere.sv`
- `rtl/core/lpu_isa_decode.sv`
- `rtl/filelist_product.f`
- `rtl/icu/filelist_icu.f`
- `rtl/icu/icu_mxm/lpu_mxm_local_imem_frontend.sv`
- `rtl/icu/icu_mxm/lpu_mxm_subsystem.sv`
- `rtl/lpu_top.sv`
- `rtlexplorer/server/architecture-drilldown-model.mjs`
- `rtlexplorer/server/configuration-overview-model.mjs`
- `scripts/vcs.sh`
- `sim/filelist.f`
- `sim/filelist_program_integrated.f`
- `sim/filelist_vxm_log.f`
- `sim/program_load/mxm_vector_column_tb.sv`
- `sim/program_load/native_chain_tb.sv`
- `sim/program_load/program_frontends_tb.sv`
- `sim/program_load/program_system_tb.sv`
- `sim/program_load/shared_dma_system_tb.sv`
- `sim/program_load/unified_mxm_long_tb.sv`
- `sim/program_load/unified_skew_commit_tb.sv`

### 新增文件（7）

- VXM 旧定时事件队列（当时新增，已在 VXM 顺序流收口时删除）
- `sim/filelist_mxm_unit_only.f`
- `sim/program_load/MXM_FIVE_QUEUE_REGRESSION.md`
- `sim/program_load/check_mxm_ownership.py`
- `sim/program_load/mxm_regression_results.py`
- `sim/program_load/unified_mxm_five_tb.sv`
- VXM 旧定时事件队列单测（同上；历史通过记录保留）

### 实际删除文件（28）

- `rtl/icu/lpu_five_macro_decoder_core.sv`
- `rtl/icu/lpu_five_macro_frontend.sv`
- `rtl/icu/lpu_five_macro_scheduler_core.sv`
- `rtl/icu/lpu_slice_imem.sv`
- `rtl/icu/lpu_slice_imem_fetch.sv`
- `rtl/icu/lpu_slice_issue_frontend.sv`
- `rtl/mxm/legacy/lpu_mxm_legacy_control.sv`
- `rtl/mxm/lpu_mxm_accumulator.sv`
- `rtl/mxm/lpu_mxm_block_accumulator.sv`
- `rtl/mxm/lpu_mxm_compute_macro_decoder.sv`
- `rtl/mxm/lpu_mxm_compute_macro_frontend.sv`
- `rtl/mxm/lpu_mxm_compute_macro_scheduler.sv`
- `rtl/mxm/lpu_mxm_dequant_macro_decoder.sv`
- `rtl/mxm/lpu_mxm_dequant_macro_frontend.sv`
- `rtl/mxm/lpu_mxm_dequant_macro_scheduler.sv`
- `rtl/mxm/lpu_mxm_imem_fetch.sv`
- `rtl/mxm/lpu_mxm_issue_queue.sv`
- `rtl/mxm/lpu_mxm_load_macro_decoder.sv`
- `rtl/mxm/lpu_mxm_load_macro_frontend.sv`
- `rtl/mxm/lpu_mxm_load_macro_scheduler.sv`
- `rtl/mxm/lpu_mxm_local_coordinator.sv`
- `rtl/mxm/lpu_mxm_local_imem.sv`
- `rtl/mxm/lpu_mxm_local_imem_frontend.sv`
- `rtl/mxm/lpu_mxm_macro_decoder_core.sv`
- `rtl/mxm/lpu_mxm_shared_accumulator.sv`
- `rtl/mxm/lpu_mxm_slice.sv`
- `rtl/mxm/lpu_mxm_subsystem.sv`
- `rtl/vxm/lpu_vxm_raw_queue.sv`
