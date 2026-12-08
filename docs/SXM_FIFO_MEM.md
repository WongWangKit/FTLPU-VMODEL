# 当前 SXM：单阵列转置与循环移位（2026-12-08）

产品执行核已切换为 MEM-buffered SXM。下文旧 FIFO 全幅描述仅为历史记录。

- T 仅接受 LocalTranspose：每 SL 一份 `8×8×16-bit` 触发器阵列（64 个元素寄存器）。按行写/按列读与按列写/按行读交替；同沿采样旧输出，再覆盖已读位置。单双平面、源/目的 SR 与方向随每块控制独立保存。间隔至少 8 拍，首输出 `C+8+s`，每层连续 8 段。数据不复位，控制和 valid 复位。
- P 为整段循环旋转：输入固定延迟 `T-1-s`，`log2(T)` 级组合 2:1 MUX，一级交换寄存器，目的端延迟 `s`。首输出 `C+T+s`，II=1，shift 可逐拍改变；段内字节顺序保持。当前 T=2/4/8。
- T/P 可并行使用不同 SR。缺拍、重复输入消费、输出冲突报错，不自动重试。`run=0` 冻结功能流水，恢复后继续逻辑周期。
- 全幅 FIFO Transpose 已移除；非 stream-format 的旧 selector 13/14 镜像拒绝，直接执行口 `local_mode=0` 也拒绝。编译器须显式发局部 T 和 MEM 对角读写/P 指令，未提供旧镜像自动翻译器。
- 完整重排为 `MXM -> LocalTranspose -> MEM Write -> DiagonalRead -> VectorRotate -> DiagonalWrite -> MEM`。SRAM 地址由 MEM 指令携带。局部 T/旋转时序保持与 CMODEL `93feea4` 的 MemBuffered 路径一致。
- T 数据容量 `T*8*8*16` bit；P 数据容量 `T*T*8*16` bit（不计控制/valid）。T4 分别 512 B 和 256 B。均为结构位容量，不是综合资源报告。

复现模块、Macro96 与 MEM 对角回归：`python scripts/test_sxm_mem_buffered.py`。新 `native_chain_tb +SXM_FIFO` 已改为每 8 拍发局部 T；整机测试需支持产品清单的仿真器单独执行，不包含在该模块回归的通过声明中。


### 本次验证

2026-12-08 使用本机 Icarus Verilog 14.0 (devel)，`python scripts/test_sxm_mem_buffered.py` 的 13 项配置通过：

- T=2/4/8：单阵列转置与全部循环移位量；连续块、空拍、单双平面、E/W 方向、并行 T/P、暂停、复位、非法发令、重复消费与输出冲突。
- T=2/4/8：真实单端口 MEM 叶存储体闭环，LocalTranspose → SRAM → DiagonalRead → VectorRotate → DiagonalWrite → 普通 Read，分别逐值核对 512/2048/8192 字节。
- T=2/4/8：Macro96 前端发令及旧全幅编码拒绝；MEM 对角读写时序、行组回绕和未触及区域回归。
- MEM 非法对角访问拒绝及普通 WriteTap 保留行为。

日志和源文件 SHA256 由运行器生成于 `build/sxm_mem_buffered/`。本次未执行完整产品顶层仿真、CModel 逐拍联仿、综合或 STA；上述通过不扩大为这些层次的签核。

---

## 历史：全幅 FIFO 路径

# 产品 SXM FIFO 与 MEM 对角线访问

本说明适用于桌面 VMODEL 的 mixed16/mixed32 工作树，父提交 `20feb3f`。历史 Unified ICU V2 报告描述的是替换前的 Triangle/WriteTap。行为参考为 [CModel e2b409be 的 SXM](https://github.com/WongWangKit/FTLPU-CMODEL/blob/e2b409be/include/ftlpu/sxm/slice.hpp)；不要用桌面 CModel 工作树或旧 38 拍实验作新版黄金参考。

## 产品路径

在当前层级中，两侧都是 `lpu_top.gen_hemisphere[h].u_half`（0 东、1 西）；T/P 的取指、发射和 FIFO 执行核归各自半球。共享 AXI、程序控制和中央 VXM 保留在顶层。这里只改变模块归属，下列发射拍和数据路径契约不变。

DDR → 既有共享 AXI / Instruction DMA → Program Relay → 半球的 SXM T/P 队列 → 本地解码、按逻辑周期发射 → `lpu_sxm_fifo_execution` → SR → MEM 或相邻 FU。两档各半球各队列 iMEM 默认为 1024 个 96 位字。没有第二套 AXI，也没有并行挂着的 Triangle。旧核源文件留给历史独测，已从产品清单移出。

| 操作 | 数据与发射规则（相对 issue 拍 C，s 是目的 superlane） |
|---|---|
| 全幅 FIFO 转置，T 队列 | 两个同向连续字节流。每 superlane 两组 8 行本地存储；读列后经过输入延迟、分级交换 mux 与输出延迟。首段 C+W+s，之后每拍一段，共 W 段；连续矩阵最小发射间隔 W，W=16 或 32。|
| 局部转置，T 队列 | 每 superlane 独立 8×8，一或两个平面，首段 C+8+s，发射间隔 8。|
| 向量旋转，P 队列 | 保持每段 8 个字节内部顺序，目的 s 从 (s−shift) mod T 取段；首段 C+T+s，可连续逐拍发射。与局部转置可用不同流同时工作。|
| MEM DiagonalRead/Write | 操作码 5/6。bank 由 ICU 队列选择。根行 r 对 superlane s 实际访问 `(r/T)*T + ((r+s)%T)`；不跨行组、不增设另一个 RAM 端口。读仍是 RegisteredR1，写仍须等该段在对应 SR 上有效。|

因此“permute 搬到 MEM”只对**行相位重排**成立。完整重排可由软件编排局部转置、临时 SRAM 的对角线写/读和段旋转。CModel 的具体例子是 `tests/subsystem/sxm/mem_vector_rotate_test.cpp`。单个对角线读不能任意改变一段内的 8 个字节顺序，也不替代跨段旋转。

## 镜像与边界

- 目标 5/6 映射到 T/P 队列，encoding=Macro(0)、word=96 bit；DDR 字节重组、WRITE、PRIME 走正常路径。全幅转置 selector=13；旧 14、旧 Native128 CTRL/EXEC 和独立任意 lane-map Permute 不作兼容解释。T/P 紧凑流操作使用头 bit 28，平面不得跨 E/W 边界。
- PRIME 在 START 前完成有界镜像解析；按描述符保留循环信息，不逐条展开 repeat。单队列当前要求描述符按执行区间不重叠；不宣称与 CModel 动态取指/预热的墙钟周期一致。全幅、局部与 rotate 的 SR 发射/消费周期是另一项独立契约。
- 当前每个 T/P 前端除了 1024×96 bit 镜像，还有至多 1024×176 bit 的预解码描述符，即每队列 12+22 KiB **逻辑容量**，未计控制寄存器、未映射物理 RAM。若后续资源收紧，优先改成有限窗口边读边解码，另验安全前缀启动和长镜像吞吐；不要改执行核的发射相位来补前端延时。
- 不再有旧 SXM 批量 WriteTap 直写 MEM 的旁路；新程序要显式发 MEM 写。普通 MEM Write 与 preserve 型 WriteTap 的叶 SRAM 逻辑未被删除。历史 FP32 四平面批作业不能原样搬来；本轮没有编译器自动转换器。
- 流缺拍、输出与直通流争用、非法队列/字格式均不得作为成功退休。复位清空有效状态，旧 SRAM 内容不能代替有效数据。不含 LPU64、综合、资源或 STA 签核。

## 如何复核

产品清单是 `rtl/filelist_product.f`。`sim/program_load/sxm_fifo_contract_tb.sv` 核对全幅及局部连续转置、旋转和错误；`mem_diag_contract_tb.sv` 交叉使用普通和对角访问，检查物理行及相邻区域；`native_chain_tb.sv` 的 `+SXM_FIFO +SXM_DIAGONAL` 使用 DDR 镜像，检查同一产品顶层上每段数据、每个目标物理行及读回边沿。输入非零向量来自顶层 SR 端口；指令由 DDR 装入，不是完整网络编译镜像或数据 DDR STORE 测试。所有仿真按根 AGENTS 的公共队列与内容寻址快照执行。
