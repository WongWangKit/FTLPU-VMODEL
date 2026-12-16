# 分布式 AXI v3.4：I 链接入与验证

## 产品行为与软件约定

- 顶层 4 个独立 I 口，每口一个 ID（0，同 ID 按序返回），每半球 2 链。原 I-Desc 的 256 位布局、LOAD_IMEM / WAIT_EVENT / SIGNAL_EVENT / END_PROGRAM 编码不变。Direct Push 与 TCM Ring 交给同一装载器。产品不再编入旧命令 RAM 和广播分发入口。
- 新版本 LOAD_QCTL：opcode=0x10，kind=9，fmt128=0，slot=0，reserved=0，queue_id 为全片绝对 QID。软件先分配 {gen,QID,base,count}，再给出同一 base、words=count（1..16）、bytes=12×words。逻辑分区上界为 512。QID<208 的半球取 QID/104，MXM 取 QID[1]，链号取 2×hem+QID[0]。有效实例数按 T 核对。未配置、目录不符、顺序或所有权错误不产生有效确认。普通 LOAD_IMEM 使用 kind=9 会在 AR 前被拒绝；不改变 QCTL 记录的任何位。目录有效性与字内容在本地写口核对，失败可能发生于取数之后。
- 每链有两份独立 Context。一个段内每个目标最多一份镜像，目标身份在最后确认前不可复用；单槽、START 后禁止重装、静默后才允许清段。相同段中不存在第二个同目标生产者，故 ACK 用物理目的、地址、last、prime 恢复事务，无需在 165 位的每条 Relay 线传播全局序号。两份 Context 保留描述符；另有发出、已收、末字、PRIME、按序退休状态。独立 B 可在 A 的字节返回前发起，依赖未满足时不准入；控制命令必须等旧 Context 全部退休。
- 读引擎默认 O8 + RX128，32 B/拍，最长 32 拍、4 KiB 分割，按每笔 AR 预留完整容量，RX 使用同步预读和同址旁路。ticket 中区分 Context、首拍偏移、包长、尾拍有效字节与镜像末包；物理 RLAST 只结算请求。再送原有 Instruction DMA 有序校验、解包器和字 FIFO，96/128 位可切换，旧镜像末字离开时可同时接下一镜像首拍。错误清空本地未交付缓存，已挂出的请求不撤销；早晚 RLAST 或无主响应隔离至可信复位，不以普通清段假装边界恢复。
- 写入按七个 MEM 站、末端 MXM/SXM、本地 VXM/QCTL 分开确认，同拍能返回两个不同目标的 ACK。确认源为目标实际 valid/ready 握手后寄存的记录，下一拍若有目标 fault 则否决提交；不是 Relay 入口握手，也不是额外的 SRAM 读回。逐字核对连续地址、重复、末字和丢失。写齐后送该目标 PRIME，按收到 PRIME 握手确认完成；QCTL 只需要写确认。真实前端 primed 和统一 START 的额外条件由顶层检查。

## XSim 单元证据

按工作树根目录执行；示例中的编号已使用，复跑须替换为全新路径。每项通过机器队列单独放行。原始输入为相应 TB 内的确定性构造。每次运行的 attempt1/config.json、invocation.json、snapshot.txt、run.log 分别给出哈希、参数、快照键及实测结果。

```powershell
python -B sim/dist/i_xsim.py D:/LPU-scratch/axi34_i_overlap3 overlap
python -B sim/dist/i_xsim.py D:/LPU-scratch/axi34_i_load2 load
python -B sim/dist/i_xsim.py D:/LPU-scratch/axi34_i_relay3 relay
```

`i_loader_tb` 使用带确定性 AR 背压、延迟首个 R 的同 ID 存储模型。A 为 2 KiB MXM 128 位镜像，B 为非对齐 17 字 MEM 96 位镜像，之后加入 3 字的 QCTL 记录与 END。以下时刻是本用例复位撤销后的物理周期；目标为带字节记分器的端口模型，不是产品计算实测。

| 模式 | A 第二 AR | 第一 RLAST | B AR | A 末字入链 | B 首字入链 | A 末字目标握手 | B 首字目标握手 | 完成拍 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 无依赖 | 3 | 61 | 8 | 161 | 162 | 168 | 163 | 196 |
| B 等事件并附加目标反压 | 3 | 61 | 213 | 189 | 218 | 199 | 219 | 247 |

无依赖用例第 161→162 拍直接换镜像，B 先到近端，退休仍按 A、B、QCTL、END 顺序。依赖用例同时改变了目标反压条件，只用于核对顺序，不把两组周期差全归给依赖。另 8 种错误注入通过：RRESP、重复 ACK、早 RLAST、QCTL 拒收、旧 opcode 冒充 QCTL、超 16 字、第二 Context 坏响应、末字 ACK 丢失。早 RLAST 令端口隔离，不伪造 CQ；第二 Context 错误使两份未退休镜像均以失败返回，首错标明 B。

`bparallel_relay_tb` 原 4 链各 24 字、每条 7×2 级满载、VXM 和末端 MEM 路由断言保留，新增检查末字后的 ACK 飞行拍。归档架构浏览器使用一份历史 JSON；保留其旧快照断言，单独用 `cd rtlexplorer; node --test --test-name-pattern='fixed AXI product' tests/snapshot.test.mjs` 核对当前产品清单只有实际装载与分发模块。此检查不代表浏览器已刷新到新结构。

`bparallel_load_tb` 实测 4 条 I 链同时跨 4 KiB，合计 8,688 B，带目标反压，逐字节检查 181×4 条 96 位指令，并核对错误半球不会发 AR。上述 3 个单元用例使用 3 份不同快照，各展开 1 次，均通过。开发中先行验证的 load1、overlap1、overlap2、relay1 也各展开过 1 次；因解包器无泡交接、错误身份、QCTL 容量、测试输入或 ABI 公共包发生变更而重新编译。旧配置的通过不计入最终结果。

## 顶层夹具适配

`native_chain_tb` 保留五种 MXM 队列、SXM 旋转、VXM、LUT、跨半球 SRF 的逐拍与数值断言。T=4、每半球 4 列、MEM 深度 32 行、MEM/MXM iMEM 各 16 字、VXM iMEM 32 字；是小容量功能配置，不是产品容量性能对照。测试通过真实 CSR 和 Ring 取镜像，测试存储端将 I-TCM 映射到独立第 5 路服务端口，另外 4 路服务真实 I 链。既有双通道 DDR 模型对一个端口同一 ID 仅支持一笔在途，故该夹具在上笔最后返回前反压同口下一 AR；O8 重叠以 `i_loader_tb` 为准。未用 D/P，无预填 iMEM。两次早期验证 D:/LPU-scratch/axi34_i_native1/case0、case1 分别通过基础负载、STREAM_MXM，均在 1,550 ns 结束；期间公共包与顶层发生变化，实际展开了 2 次，不拿早期快照作最终验收。

| 运行目录（D:/LPU-scratch/ 下） | 运行期参数 | 结果及 XSim 结束时刻 |
|---|---|---|
| axi34_i_macro3/case0 | 默认 | PASS，1,550 ns |
| axi34_i_macro3/case1 | STREAM_MXM | PASS，1,550 ns |
| axi34_i_sxm3/case0 | SXM_FIFO | PASS，256 段，488 ns |
| axi34_i_sxm3/case1 | SXM_FIFO + SXM_DIAGONAL | PASS，256 段、256 次对角行返回，842 ns |

四次复用唯一快照 `f167d2d7f20889cbe648def8d13ac963e364b3a965c8d4041716edebaae28566`，仅首例展开。清单为 `D:/LPU-scratch/axi34_i_macro_build3/sources.f`：归档时逐文件哈希核对无差异，但与现行产品清单相比包含测试存储模型及两个未实例化的 ICU 库文件（`rtl/icu/icu_mem/lpu_mem_subsystem.sv`、`rtl/icu/icu_mxm/lpu_mxm_subsystem.sv`），后两行在快照生成后从产品清单去掉。此组证明的是真实顶层执行，不作删项后的独立构建证据。以下从当前清单重新复现，不需要旧库或旧快照：

```powershell
foreach($mode in 'macro','sxm'){
  powershell -NoProfile -ExecutionPolicy Bypass -File sim/program_load/run_fu_chain.ps1 -Build "D:/LPU-scratch/axi34_i_${mode}_build4" -Results "D:/LPU-scratch/axi34_i_${mode}4" -Mode $mode
}
```

历史失败：`axi34_i_macro2` 两例通过，但当时同一快照的 `axi34_i_sxm2/case0/attempt1/run.log` 于 50 µs 超时；该轮第二个 SXM 参数未启动。外部镜像分支没有驱动 LUT 的两个空闲写使能，已改为初始化为零并增加进度打印。期间另有 Native 窗口控制改动，未做逐因素隔离，不能认定是某一因素单独引起超时。外部数据驱动与数值、时序断言均保留。I 链负责的全部运行累计 16 次、11 个不同键、11 次展开、15 次通过、1 次历史超时；用于上表和单元结论的 7 次运行共 4 个键、4 次展开，全通过。未覆盖所有参数组合、跨时钟或物理频率。

## 删除两条旧 ICU 库清单项后的复验

已执行上面的 macro4/sxm4 命令。再次复现时请改用新的构建和运行编号。两个 `sources.f` 相对于产品清单仅追加 `sim/miu/ddr4_dual_channel.sv`；XSim 另加同一份 `native_chain_tb.sv`。快照键 `724eae74869a5859d62d17c4cac6a013095c6de8130092e39457368d90208aff`，4 次运行、1 个新配置、1 次展开；case0 编译展开，余下 3 次只启动 xsim。四组运行输出目录各自独立。

| 证据（D:/LPU-scratch/ 下） | 实测结果 |
|---|---|
| axi34_i_macro4/case0/attempt1/run.log | 基础链 PASS，1,550 ns |
| axi34_i_macro4/case1/attempt1/run.log | STREAM_MXM PASS，1,550 ns |
| axi34_i_sxm4/case0/attempt1/run.log | SXM_FIFO PASS，256 段，488 ns |
| axi34_i_sxm4/case1/attempt1/run.log | SXM_FIFO + SXM_DIAGONAL PASS，256 段、256 次对角返回，842 ns |

本次复验与 macro3/sxm3 的四个结果一致，证明上述执行不依赖这两条旧库清单项。两轮编译的 `rtl/lpu_top.sv` 均为 SHA-256 `39102d5b2d760f439ce7a758e9b346cbce0131ea604267cd775744518fc4e237`。复验后工作树的 I 口首错/隔离时清除后续描述符依赖逻辑另有更新，本表不能替代该处更新的失败排空验证。至此本报告累计 20 次运行、12 个不同键、12 次展开、19 次通过及 1 次保留的历史超时。

### I 口失败排空修复后的同版复测

`axi34_i_macro5` 和 `axi34_i_sxm5` 四例共用 5b925748… 一份新快照，各项退出 0。两项原生链覆盖 CSR/DDR、五种 MXM 队列、SXM、中央 VXM、对侧 SRF；两项 SXM 均检查 256 段，对角模式检查 256 次返回。I 侧开发累计 24 次运行、13 个键、13 次展开。另有正式容量 T2 ARM=1 的 `axi34_01/poison_before` 在 56 ns 报 poisoned WAIT did not drain，`axi34_01/arm16` 修复后得到两笔失败退休，清段后新程序在第 633 拍通过。该组单列在顶层账本，不计入上述 I 侧计数。
