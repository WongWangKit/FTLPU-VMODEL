# Unified ICU V2：develop_hz 联调版本的验收边界

基于 `55333e2ef065cb068dc1065e6cb59651d03737af`。生产入口是 `rtl/lpu_top.sv`，生产源清单是 `rtl/filelist_product.f`。V2 审核包所测 RTL 清单摘要为 `e2d1b6e80209bf06c2a8dad09cd20a4488eeb78c0a4bda089d3a69d0c58f5521`。这是 LPU16/32 功能联调版本，未签整机物理时序。

## 实际接入的 SXM

- 产品路径：`lpu_top → lpu_fu_subsystem_cluster → gen_sxm_execution.u_sxm_subsystem (lpu_sxm_subsystem) → sxm_triangle_writetap_core → sxm_triangle_full_core`。发射端使用 `lpu_sxm_native_issue_calendar`；装载的是 native 128-bit CTRL/EXEC 事件。新日历的接入没有替换执行核。
- 已测的是这条 **Triangle + WriteTap** 路径：FP16/FP32 各检查 1024 个元素（2/4 个字节平面）；缺少高字节平面的负例在第 8 个逻辑周期报错，MEM 提交为零。结果来自 `ZJ_tap_fp16 / ZJ_tap_fp32 / ZJ_tap_drop`。
- **未接入 CModel main 的 FIFO transpose。** 对照 `FTLPU-CMODEL@e2b409be` 的 `include/ftlpu/sxm/{slice,fifo_timing,fifo_transpose}.hpp`：SxmSlice 实际构造 SxmFifoTranspose；对于 LPU16/32，首个 superlane 的首输出相对该操作开始分别为 16/32 拍，其余 superlane 再加各自偏移。这是对照模型的契约，不是本次产品 RTL 的实测值；不得沿用早期实验的 LPU32 38 拍来签新版。也不声称支持该模型的新 SXM 镜像或跨 superlane rotate。
- 后续接入以同一编译镜像核对：描述符编码与字宽、源/目的 stream、每 superlane 首末数据拍、连续 transpose、缺失输入报错及最终 MEM/DDR 逐值结果。不要把实验 overlay 或同名 ICU 文件被编译视为完成接入。

## V2 的改动与证据

1. VXM 清除反馈槽时按合法物理 tail 索引；单端口 SRAM 的同步读写与可见复位状态分开；Expert 段表的同步写端口与异步复位控制分开。未更改产品配置、共享 AXI 或指令集。
2. develop_hz 的 42 项继承能力：40 项达标；五队列 count-free MXM 的正式投影数值闭环、Raw96 VXM 混合精度完整覆盖仍为部分通过。43 项主仓 ICU 迁移均有路径证据，其中一项由区域 FIFO 实现等价缓冲功能；这不是完整 ISA 签核。
3. 恢复出的 42 份 r04 刺激按两档几何和两种 Wave 配置组成 168 组 A/B，原始事件全部一致。历史 280 项的完整标签清单缺失，不宣称逐项复测 280 项。Loader 的双半球错误/重装测到真实叶写与 ACK；公开 Host 命令仍按单个全局队列号寻址。
4. 两条独立 FP16 NEG 产品路径各完成 8 次输入 LOAD、4 次结果 STORE，64/64 结果正确。正式 LPU32 DeepSeek Top-K 入口仍在 START 前拒绝 q0 的双 StreamFloat32 MUL（DDR 字节地址 79244，fault 18）；没有 Attention 最终 DDR 数值。两者不能互相代签。
5. 综合后单模块报告与功能回归分开：例如 Expert Loader 在 VU19P、2 ns 约束下最差 setup 为 −0.866 ns。没有用单模块报告替代完整产品综合或布局布线 STA。

对应审核包：`ftlpu_unified_icu_integration_v2.zip`。原始日志、计数和两个能力矩阵见包内 `TEST_MATRIX.csv`、`DEVELOP_HZ_CAPABILITY_MATRIX.csv`、`MAIN_ICU_ADOPTION_MATRIX.csv` 及 `analysis/`。本次发布不附快照、波形、构建产物，也不包含并行开发中的 RTL Explorer 工作区改动。
