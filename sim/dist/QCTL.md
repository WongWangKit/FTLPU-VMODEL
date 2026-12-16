# 分布式 AXI v3.4：QCTL 变更和核验

在双半球 228 个逻辑队列上，MEM 和 MXM 的控制记录、队首、逻辑时钟、下一条判断与 CE 已移入半球内七站。启动、事件及测试范围见下文；仍需验证的边界单列，不以控制器单测推断整机时序。

## 数据路径和契约

- 基线 `main 07a983fd16a090a1ca5a5e8e0b16321666133316`。删除旧 `lpu_qctl_global_subsystem`、`lpu_qctl_event_buffer`、`lpu_qctl_relay_chain`、`lpu_qctl_relay`。保留 load_manager 仅做配置目录、容量及 CSR 物理地址转队列；沿用 endpoint 与 controller 的四类 96-bit 指令，补了暂停时不误退休。旧全局事件表不参与产品和新单测。
- `lpu_top.gen_hemisphere[h].u_half.g_qctl.queues.g_station[s].station.g_local[k].ep` 为真实控制器位置。每侧站 0–5 各 16 个 MEM，站 6 为 8 MEM + 10 MXM，各站保留 16 条/队列存储和有效位；全局目录上限仍为 512。物理模型为局部寄存器阵列、组合读，非同步 SRAM 面积或频率结果。顶层不再往返 CE 或每队列的 32 位逻辑时钟，保留旧兼容控制握手、观察端口与 `qctl_fire`；首错时读取 `qctl_fault_code_o` 与 `qctl_fault_qid_o`，非队列故障不应将 QID 作为归因。
- 预装目录：`0x4168=1` 进入配置，`0x4120/24` 代次，`0x4150={count[4:0],base[8:0],qid[7:0]}`，`0x4164=1` 写目录。每队列只选一种写入方式：旧 `0x4154..60` 地址与三字，`0x4164=2` 提交；或新 I-Desc 指定绝对 QID 和逻辑地址，按 QID 奇偶与半球唯一写主。握手时仅实际目标写入合法记录才置 `qwrote`。重复、越界、CSR 与 I 混写、末字不符、保留位非零、周期倒序均不能 PRIME。分区错误或不支持的 T/目标必须先清故障。
- `0x4168=0` 退出装载，产品 START 后仅新发射按 CE 推进，已发波与运算后端不受 CE 暂停。独立 QCTL 可由 `0x4168=2` 手动跑；曾运行的队列需先清代次，不允许再当作一份新队列与产品 START 绑定。CSR 清代次 `0x4168=4` 受运行锁、CQ 排空、同拍新预留及故障条件保护，不清已承诺的 AXI 写。
- 屏障：默认外部 token/ready；配置期写 `0x4100..1c` 参与 mask 再写 `0x4174=1` 切为该代固定集合的内置模式。参与者到达后保持队首，站内、半球、双侧按全局 QID 轮询归约 NOTIFY；下一物理拍消费胜者与全部 SYNC。禁止参与者自通知。内置模式关闭外部同步与通知握手。
- 普通路由：配置期写上述目标 mask、`0x4128=tag`、`0x4170=(signal<<8)|producer`。源 0–3 为 I，4–19 为 D，20–23 为 P。每源一条固定路由，可多播，每目标至多绑定一个静态源。每源一条预留消息位，独立寄存逐站转发，只到最远参与站；各目标以计数邮箱保存同 epoch 同 tag 的到达次数，支持 16 次早到，溢出报错，失败通知不释放 WAIT。信号只能来自源实际完成，传入 QCTL 的不是 AXI、页授权或 Bank 时序。顺序及身份由静态唯一绑定、单时钟有序管道和排空换代保证；不支持任意消息网络重排。
- 兼容原子入口：仍支持 `0x412c` 的 immediate/信号配置。一次只有一个活动集合，各目标保存自身参与位与 tag，站→侧→两侧归约，全部 match 后登记 COMMIT，下一拍实际同时 consume；仅收齐实际消费后报告物理拍 receipt，保持至 ACK。相同程序周期多条记录不会被 CE 跳过。错误 tag 不允许晚到的兼容请求覆盖；无关静态目标可继续。原子释放是统一时钟一步寄存承诺，不代表 FU 一定同拍首发。
- MEM_PACKET：按 QID 保持 `qctl_mem_packet_valid_o` 和 ordinal 到对应 `qctl_mem_packet_retired_i`。按 SOFTWARE 的 `docs/queue_control_v39.zh-CN.md:59` 与 `runtime/src/runtime/binary.cpp:1899–1905`，该退休必须来自外部 Native transport store 的对应同步包，不能以计算 MEM 最后一条、DMA 完成或写提交补齐。现役产品没有对应带 ordinal 的同步包执行器（参见 `docs/program_load_integration.md:165`）；本次验证握手保持与错误队列不释放，尚未建立该执行器的本地端到端证明。

## 复现与验证边界

正式工作树执行 `python -B sim/dist/qctl_run.py D:/LPU-scratch/<新目录>`，可在末尾追加需要的一个或多个 TB 名。Windows 全机 v1_admit 队列、v1_xsim 哈希及独占快照；每个 case 目录中的 `admission.jsonl`、`attempt1/config.json`、`snapshot.txt`、`run.log` 分别为准入记录、顺序源码及工具哈希、缓存键、仿真记录。新 `sim/dist/qctl_fixture.sv` 只是连线、观察和驱动，实例化产品双半球局部队列与协调器，未复制产品逻辑。旧 program_eventslots_tb 原先断言全局表八项及两个 receipt；新版改验单 CSR 通知在占满时拒绝第二份、稳定 receipt、旧代丢弃、未来代报错、同拍多条及清代次。它不证明仍有旧八项容量。

### 本次记录

以 D:/LPU-scratch 为前缀。用例与配置计数按不同顶层和编译内容区分，不按同用例中复位次数扩张。

|目录|用例|结果|
|---|---|---|
|axi34q01|unified_qctl_phase_tb|首次超时；西侧/MXM 全局 QID 转本地下标越界，修正 104/208 分界后重跑|
|axi34q02|unified_qctl_phase_tb|PASS；Q0 和 Q220–227 在同拍释放，wall=44（含复位计数），receipt=40，ACK 反压稳定|
|axi34q02|program_qctl_tb|PASS；四类指令、错 tag、跨代和原子 receipt|
|axi34q02|unified_qctl_packet_tb|PASS；两侧独立消费、错误 QID 退休不放行、ordinal=9 等待|
|axi34q03|qctl_dist_tb|首次超时；测试构造重复分配 Q104，目录拒绝，修正刺激后重跑|
|axi34q04|program_eventslots_tb|PASS；同周期记录、旧代、未来代与清代次|
|axi34q02|unified_qctl_bounds_tb|PASS；Q219、Q227、空掩码及未配目标、未来代、17 条、Q228、重叠和末字迟到；七个边界 case 故障码依次 00/20/20/20/11/11/12|
|axi34q05|qctl_dist_tb|PASS；四链同拍实写、24 个独立源同拍到达后各消费一次（共 24 次）、两轮获选 Q1→Q107、自锁与越界拒绝|
|axi34q06|qctl_csr_tb|PASS；静态绑定、屏障、错代/重复 receipt、运行中或未排空时清代次被拒、故障后清理|

合计 7 个定向用例均取得 PASS；包含首次失败在内 9 次 XSim 运行、9 种内容键、9 次实际展开。两次重跑分别因 QID 换算 RTL 修复、重复 QID 的测试输入修正，不是同一配置无故重建。清理后与工作树逐文件哈希完全相同的独立 XSim 是 axi34q02 的 bounds 与 axi34q06 的 CSR。

本次正式工作树的 7 个独立顶层均用 pyslang 12.2.0、对应 `sim/dist/qctl*.f`、`--timescale 1ns/1ps` 做静态绑定，均 0 error。另通过 `sim/miu/check_historical_roots.py --top program_eventslots_tb`，0 error、11 个未连接观察口警告。XSim 早期运行后 `rtl/miu/lpu_miu_cfg_pkg.sv` 删除了 MIU 动态分配的类型和函数（包括 `waves`、`folded_mod` 等），未改变 QCTL 实际使用的 qout_t/qin_t。在通过的 axi34q02 前三个用例、axi34q04 和 axi34q05 对照 config.json 的有序文件哈希时，仅此包不同；这些不是清理后再跑的 XSim 结果，清理后仿真另见后续用例。

### 不能由这些结果推出

尚未覆盖任意分片 join、同目标多生产者重排、外部 ACK 重放/乱序、独立跨时钟域、可变延迟提交树、满邮箱反压回生产者的任意长流。当前配置限制为固定每源通道、同代同 tag 包序、每目标 16 条静态计数额度，依赖软件验证有界次数及无环，不应宣称通过 §5.3 的通用拥塞/故障矩阵。兼容 CSR 仍保留配置 mask 与旧 epoch/tag 入口，不宜据此声称物理布线或时序收敛。未做综合、布局或性能推断。

### 清单清理后的补测

`D:/LPU-scratch/axi34_01/qfinal/` 重跑 phase、program_qctl、packet、eventslots、qctl_dist 五项，分别独立展开、退出 0。连同同内容的 bounds、CSR，两侧局部控制的最终七项均有实际 XSim 记录；含开发过程 14 次运行、14 个键、14 次展开。普通事件硬件容量和协议范围不因补测扩大。
