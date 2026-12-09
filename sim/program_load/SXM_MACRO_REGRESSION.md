# SXM Macro96：正式工作树改造及验收

- 绝对路径：`C:/Users/huazh/Desktop/LPU/lpu_src/FTLPU-VMODEL`；分支：`main`。开工 `2429568` 工作树干净，核对远程后只作快进，基线和 origin/main 均为 `ef00bda18403b7169b0a7ea2236f09b5f1fafc05`。本轮不创建提交、不推送、不新建 worktree。
- [当前位域、模块接口与发射规则](../../docs/SXM_FIFO_MEM.md)；[ICU 层级](../../docs/icu_module_hierarchy.md)。冗余的五个文件已物理删除。产品代码和 TB 都不提供旧镜像兼容分支。
- [运行目录](D:/LPU-scratch/sxm_v1_1796738726610/)；[逐用例参数、通过标记、快照及最终源码核对](D:/LPU-scratch/sxm_v1_1796738726610/functional_results.json)。每次仿真均通过整机共享准入门，使用独立运行目录，运行时参数变化不重新展开。

## 文件和测试入口

| 类别 | 新增、修改、删除（相对仓库根） |
|---|---|
| 新增产品 RTL | `rtl/icu/icu_sxm/lpu_sxm_{local_imem,imem_fetch,macro_decoder,macro_scheduler,macro_frontend,local_imem_frontend,subsystem}.sv` |
| 修改产品集成及清单 | `rtl/core/lpu_hemisphere.sv`，`rtl/filelist_product.f`，`rtl/icu/filelist_icu.f`，生成的 `sim/filelist.f`、`sim/filelist_program_integrated.f` |
| 删除 | `rtl/icu/icu_sxm/lpu_sxm_fifo_frontend.sv`、`rtl/icu/icu_sxm/lpu_sxm_native_issue_calendar.sv`、`rtl/icu/icu_sxm/lpu_sxm_native_subsystem.sv`、`rtl/sxm/lpu_sxm_subsystem.sv`、`rtl/program_load/lpu_native_issue_calendar.sv` |
| 修改回归 | `scripts/test_sxm_mem_buffered.py` 使用共享调度器、独立 scratch 和可复用的 XSim 快照，保留 Icarus 后端；`sim/program_load/{native_chain_tb,sxm_fifo_contract_tb}.sv` 改为真实 v1 字段顺序，保留原数值和发射边沿检查；`top_profile_tb.sv` 更新真实实例层级。 |
| 新增验证 | `sim/program_load/{sxm_macro_stream_tb,sxm_macro_long_tb}.sv`、`sim/program_load/check_sxm_sources.py`、`scripts/make_sxm_macro_reference.py` 及本报告 |
| 文档 | `docs/SXM_FIFO_MEM.md`、`docs/icu_module_hierarchy.md` |

**独立参考：** `make_sxm_macro_reference.py` 用只读 `git archive` 读取 CMODEL `93feea4505d5bcea2fe852192e1e71f54e05cde2`。用该提交的三个 RTL target JSON 生成硬件头文件，编译其 `encode_sxm_stream_operand` 与原单测 `mem_vector_rotate_test.cpp::check_raw_macro` 的打包语句，再把生成的 96-bit 字送入产品 SXM 私有 SRAM。两队列各期望三次发射：T 在 C20/28/36，P 在 C20/21/22；另核对每次的源流、目的流、pair 和几何相关 shift。此项是 CModel 产物与 RTL 的格式/逻辑周期对照，不是 CModel 全量或逐墙钟拍联仿。

**命名边界：** 21 个 `lpu_sxm_*` 声明在整个 `rtl/` 唯一，产品使用七个权威 ICU 模块。若连归档 Triangle 自带的历史对比副本也算在内，仍有 10 个 `sxm_*` 名称各自重复，全部位于受保护的 `rtl/sxm_native/`，均不进产品清单。该例外不会伪报为全目录零重名。

## 长镜像暴露的首错及修复

12 条各有不同操作数的扩展模板（29 个 96-bit 字）使第 11 条的 194-bit 调度字段落在字内偏移 95。初版解码器要求一次取齐 194 bit：三个物理字此时最多只剩 193 bit，而 288-bit reservoir 也无法再接收完整的下一字。结果在逻辑拍 C92 没能发出第 11 条；增加 iMEM 或放宽时序检查都无法消除这个停滞。最终实现先消费六个 32-bit 字段，再单独读取并校验 2-bit target。外部镜像、FIFO 深度、发射日历和执行核延时不变。保留[修前首错日志](D:/LPU-scratch/sxm_v1_1796738726610/long/attempt1/run.log)，不把中间版本的其他绿色记录计入最终验收。

**保护范围：** [源码核对](D:/LPU-scratch/sxm_v1_1796738726610/protection.log)覆盖 MIU、多 AXI、MEM、MXM、VXM、QCTL、Triangle 归档与 SXM 执行核等 187 个已跟踪文件，均与基线一致；该集合下也未添加新文件。[MIU 静态矩阵](D:/LPU-scratch/sxm_v1_1796738726610/miu-static/manifest.json) 的 83 个配置全部完成静态检查。清单另列 299 个计划运行项，本轮没有将它们作为 299 个动态通过项。

## 最终源码验收（XSim 2023.2）

**25 个运行用例，22 种展开配置，22 次实际展开，全部通过。** 同一 `native_chain_tb` 快照运行三种场景；同一 T=2 流式快照运行手工边界和 CModel 码流。计入迭代调试的累计展开为 35 次，其中 13 次属于中间源码或中间 TB，不计入最终证据。最终计数逐文件对照编译时 SHA-256、退出码、通过标记与仿真正常结束；不是只看矩阵脚本的汇总行。

| 最终运行范围 | 用例通过 | 实际判据及结果 |
|---|---:|---|
| `test_sxm_mem_buffered.py` 中全部场景 | 13/13 | T=2/4/8 各跑执行核、真实 MEM 往返、SXM 码流、MEM 对角契约；另跑非法对角访问拒绝。经转置、写 SRAM、对角读、旋转、对角写、普通读，逐值核对 512 / 2,048 / 8,192 B。 |
| CModel 生成的 T/P 指令镜像 | 3/3 | T=2/4/8 的每档六条发射均命中预期逻辑拍、操作数一致。[T2](D:/LPU-scratch/sxm_v1_1796738726610/final_verify/cmodel_t2/attempt1/run.log) · [T4](D:/LPU-scratch/sxm_v1_1796738726610/final_verify/cmodel_t4/attempt1/run.log) · [T8](D:/LPU-scratch/sxm_v1_1796738726610/final_verify/cmodel_t8/attempt1/run.log) |
| 有界 PRIME、正负码流及长镜像 | 2/2 | [专项](D:/LPU-scratch/sxm_v1_1796738726610/final_verify/stream_final/attempt1/run.log)内 17 项检查；[29 字长镜像](D:/LPU-scratch/sxm_v1_1796738726610/long_trace/attempt1/run.log)在 fetch 未结束时 START，C12 至 C100 每 8 拍一条，暂停 6 个时钟不多发或漏发，另验证 4 种装载拒绝及复位重装。 |
| `lpu_top` 原生链、`+SXM_FIFO`、`+SXM_FIFO +SXM_DIAGONAL` | 3/3 | 五个 MXM 队列与原生链到达对侧 SRF；32 lane 转置首输出偏移 8 拍，4 个端口共 256 个分段；[组合用例](D:/LPU-scratch/sxm_v1_1796738726610/final_verify/diagonal/attempt1/run.log)同时核对物理对角行和 256 个 RegisteredR1 返回。 |
| 系统装载、共享 DMA、产品尺寸、半球旁路 | 4/4 | `program_system_tb` 从 AXI 装入 3 段并由 MEM/MXM 执行；[共享 DMA](D:/LPU-scratch/sxm_v1_1796738726610/final_verify/mixed32/attempt1/run.log)真实 8 次输入 LOAD、4 次结果 STORE，64 个 FP16 值全对；`top_profile_tb`、`hemisphere_bypass_tb` 的尺寸、冲突优先级与单次写入检查通过。 |

`xvlog` 单独编译产品清单（157 文件）、程序集成清单（157）、ICU/SXM 子集（12）、MIU 系统清单（160），4/4 退出码 0，无错误或重定义。独立 MEM/MXM/VXM 源码所有权检查通过。未跑全量 CModel、全量 MIU 动态回归、综合或 STA；上表不作这些范围的签核。

## 复跑

在正式 VMODEL 根目录启动，`$out` 每次选用新的 scratch 子目录。下面的 `lpu_single_job.py` 是共享整机准入门，`v1_xsim.py` 按源码及配置散列复用快照。不要绕过准入门直接并行启动 XSim。

```powershell
$out = "D:/LPU-scratch/sxm_" + (Get-Date -Format yyyyMMdd_HHmmss)
$gate = "../../learn/common/lpu_single_job.py"
$xsim = "../../learn/vmodel_main_icu_merge_20261201/scripts/v1_xsim.py"
$repo = (Resolve-Path .).Path
python -B sim/program_load/check_sxm_sources.py
python -B scripts/test_sxm_mem_buffered.py --sim xsim --out "$out/buffered"
python -B scripts/make_sxm_macro_reference.py "$out/cm_fixture"
python -B $gate "$out/long" python -B $xsim $repo WORK sim/filelist_program_integrated.f sim/program_load/sxm_macro_long_tb.sv --marker '^PASS '
python -B $gate "$out/T4" python -B $xsim $repo WORK sim/filelist_program_integrated.f sim/program_load/sxm_macro_stream_tb.sv --marker '^PASS ' --param T=4 --arg CMODEL --input "$out/cm_fixture/T4/reference.hex"
```
