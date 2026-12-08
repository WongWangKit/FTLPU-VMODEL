# VXM 顺序流与静态 LUT 接口：变更及验收

工作树：`C:/Users/huazh/Desktop/LPU/lpu_src/FTLPU-VMODEL`；分支：`integration/unified-icu-v1-20261202`；起点：`26b8579cb5bc53519c52ffb15ad9d84676c6286e`。开工时工作树干净。此次交付为未暂存源码，不含提交、推送或综合结果。

## 产品接口

- 程序装载仅接受 VXM target **4**、queue **0–7**、encoding **0**、每字 **12 B**。从 East 分发到中央 VXM 一次，每队列独立检查重复装载；新程序复位后可重新装入。数值 14 和原来的 128-bit 定时事件不再是可用的 VXM 格式。
- 每队列：私有 iMEM → fetch → 96-bit ISA 字 → 单次译码 → 配置 FIFO → 指令控制器 → 执行核。字 FIFO 的 LAST 是额外 1 位；译码后的配置是 **91 位**（7 位局部指令、15 位全局配置、32 位 repeat、4 位阶段控制、1 位立即数有效、32 位立即数）。带时间戳的 context FIFO 条目为 **123 位**。执行核在产品中始终使用顺序模式；其独立底层接口不变。
- `lpu_top` 的两组同步输入与 schedule/START 无关，`valid` 为 1 的上升沿生效，无 ready。范围配置为 `lut_config_{valid,bank,input_min,segment_width}_i`（1/2/16/16 位），segment_width 须为正的有限 FP16 正规数；条目写入为 `lut_write_{valid,bank,address,k,b,log}_i`（1/2/6/16/16/50 位）。bank 0/1/2/3 为 EXP/RECIP/RSQRT/LOG。EXP 的 k、b 各用 13 位，上 3 位非零会报错而非截断；RECIP/RSQRT 各 16 位；LOG 使用独立的 50 位载荷。一次写同一 bank/地址，广播到所有 tile/lane。测试先配置再运行；未定义运行中重写同一查表项的读写一致性。
- 控制器和顶层不再选择第二套 VXM 指令源。受保护的执行控制模块仍有三个旧汇总输入，顶层将其固定为 ready=1、idle=1、fault=0；它们不存储、译码、发射指令，也不编程 LUT。未更改 MIU、各 AXI 引擎、MEM/MXM ICU、SXM、QCTL、独立装载包或 VXM 执行切片。

## 本轮文件

| 类别 | 路径（相对于正式工作树） |
|---|---|
| 产品 RTL | `rtl/icu/icu_vxm/{lpu_vxm_subsystem,lpu_vxm_local_imem_frontend}.sv`；`rtl/lpu_top.sv`；`rtl/core/lpu_hemisphere.sv`；`rtl/integration/lpu_product_program_relay.sv`；`rtl/program_load/{lpu_program_load_pkg,lpu_program_control_system,lpu_program_load_distributor}.sv` |
| 清单 | `rtl/filelist_product.f`、`rtl/icu/filelist_icu.f`；通过已有生成器更新 `sim/filelist.f`、`sim/filelist_program_integrated.f`。`sim/filelist_vxm_log.f` 原先就不包含退休文件，核对后未改。 |
| 适配 TB | `sim/program_load/{unified_vxm_eight_tb,unified_vxm_fp16_tb,hemisphere_bypass_tb,program_system_tb,native_chain_tb,shared_dma_system_tb}.sv`；`sim/tb/vxm/lpu_vxm_slice_tb.sv` |
| 新增 | `sim/program_load/vxm_descriptor_tb.sv`、`sim/program_load/check_vxm_sources.py`、本报告 |
| 删除 | `rtl/vxm/lpu_vxm_subsystem.sv`（同名旧实现）、VXM 旧定时事件日历及其专用 TB |
| 历史报告 | `sim/program_load/MXM_FIVE_QUEUE_REGRESSION.md` 仅标注退休文件，未改历史判定。 |

## 用例适配与复现

- 八队列、FP16 单元及 hemisphere 测试改用正式端口；非 LUT 测试将静态口禁用。保留地址、发射边沿、repeat、SR 和数值断言。`program_system_tb` 为通配实例补齐静态输入。
- 独立 slice 单测将 SystemVerilog 保留字 `cell` 改为局部索引名 `dst_cell`，VCS 专属的 VPD 调用只在 VCS 编译。未改动切片 RTL、FP32 参考值、双方向或时序断言。
- `native_chain_tb` 在 START 前写四个 LUT bank，保留原 LOG 值并增加对另外三个 bank 每个 tile/lane 的检查。端到端链通过 DDR 装入 Q0/Q1 的 NOP、NEG/BYPASS；检查同拍发射、原 MXM 结果和最终 SRF。该向量的符号翻转可逐位核对，不据此声称支持通用 BF16 运算。
- `shared_dma_system_tb` 保留共享 AXI 的实读实写及 FP16 黄金值；删除旧日历激励。新增描述符用例在命令 RAM 入口检查全部队列、重复、复位、非法格式/目标和 iMEM 末地址，不以它代替实际 DDR 装载。
- 运行源码审计：`py -B sim/program_load/check_vxm_sources.py`。四份 xvlog 清单及功能回归均经过 `learn/common/lpu_single_job.py` 的整机门控；功能回归使用 `learn/vmodel_main_icu_merge_20261201/scripts/v1_xsim.py` 的内容寻址快照。每项的 TB、参数、plusarg、镜像路径见 `attempt1/invocation.json`，源码 SHA-256、工具和展开选项见 `attempt1/config.json`。在缓存上只复用展开；每次仿真均有独立日志。
- [原始运行目录](D:/LPU-scratch/vxm_single_1796658958542/)；[逐用例索引及最终源码散列核对](D:/LPU-scratch/vxm_single_1796658958542/functional_results.json)。

## 两个容易混淆的结果

1. **非法操作数在译码时拒绝。** 单独翻转 Q0 镜像的操作数字段，Q0 在 PRIME 后、调度拍 0 报前端错误，顶层编码为 16+2=18。旧负例期望 16+4=20，那是已启动后的数据/执行错误。新负例只接受 18，且要求仅 Q0 报错、执行核未报错、全程无 START 应答、无配置发射、无结果。没有放宽为“任意错误皆可”。
2. **八队列默认反馈用例仍失败。** 八路从 iMEM 末两字 1534/1535 取指。三次 repeat 写 SR 的正例通过；同一展开换成反馈目的地时，头部使用立即数，没有消费尾部先前的结果。本地调度拍 48，tile 0 的两个尾级均记录反馈有效位 `ff`、消费位 0；调度拍 50（测试台墙钟第 82 拍）执行核报错。将开工前 HEAD 以只读源码快照重跑，同序的 18 条 repeat、反馈和首错记录与当前版全部相同。保留原默认正例及其 FAIL，不将其重记为通过，也不改执行核的防覆盖逻辑。若产品要求连续三次向反馈槽写入且从不读取，需要单独确定丢弃/覆盖/消费契约。

## 最终源码上的实测结果（XSim 2023.2）

| 测试台 / 场景 | 用例 | 实际判定和关键观察 | 原始运行子目录 |
|---|---:|---|---|
| native_chain，默认 / 编译器 FP16 / 非法操作数 | 3 | 3 PASS；端到端全 4 tile × 8 lane，四个 LUT bank；编译器向量在 VXM 和顶层 SRF 均逐值匹配 64 个 FP16；负例在 START 前被 Q0 拒绝 | `chain_final`、`vector_final`、`vector_bad_final` |
| unified_vxm_eight，反馈 / 写 SR | 2 | 1 FAIL、1 PASS；见上方同版 A/B 与开工基线对照 | `eight`、`eight_sr`；只读对照 `eight_head_control` |
| unified_vxm_fp16 | 1 | PASS；单元级 16 个 FP16 结果 | `fp16` |
| hemisphere_bypass / program_route | 2 | 2 PASS；SXM 尾部先行，VXM 下一拍只写一次；双向广播请求对中央 VXM 也只投递一次 | `bypass`、`route` |
| lpu_vxm_slice 独立底单测 | 1 | PASS；未连接 sequential 输入，原接口在两个传播方向均通过 FP32 双相数据、四级加法及逐行周期检查 | `slice_final` |
| shared_dma_system，mixed32 CASE=60 | 1 | PASS；真实共享 DDR，64 个 FP16 黄金结果，8 次数据 LOAD、4 次 STORE；程序 26 次 AR、数据 8 次 AR、4 次 AW、4 个 B | `ddr` |
| program_system / top_profile | 2 | 2 PASS；三个程序段从 DDR 到 MEM/MXM；双 tile 配置、东西半球走线和 SR 排空 | `system`、`profile` |
| 新描述符边界测试 | 1 | PASS；包括在深度 16 的 iMEM 中装 2 字：base=14 合法、15 越界 | `descriptor_final` |

**计数：最终 13 个功能用例，12 PASS / 1 FAIL，10 个不同展开配置，实际展开 10 次**；同一配置仅因运行时参数不同而重用快照。遍历每个配置保存的源码散列，与最后的正式工作树逐文件一致。全流程实际 xelab 13 次：另外 2 次属于修正夹具前的 descriptor / native_chain，1 次为只读 HEAD 对照；最初的 slice 保留字在 xvlog 已报错，未展开；上述尝试均不算最终用例。

**编译及保护检查：** 产品清单 151 文件、程序集成清单 151、ICU 的 VXM 及父依赖子集 11、MIU 系统清单 154；四次独立 xvlog 均无错误、警告或重定义。VXM 单实现与退休符号扫描、MEM 六模块及 MXM 五队列所有权检查均通过。`sim/miu/static_check.py` 的 [静态矩阵](D:/LPU-scratch/vxm_single_1796658958542/miu-static/manifest.json) 为 83/83；对应的 299 个运行条目没有作为功能仿真计数。[保护区比对](D:/LPU-scratch/vxm_single_1796658958542/protection-check.txt) 中 129 个在库文件相对开工 HEAD 无差异。未执行综合、STA 或全芯片签核。
