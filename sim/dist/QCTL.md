# 分布式 AXI：QCTL 与 Native 同步包

## f81b97e 之后：事件、回执和信用

产品顶层 `lpu_top` 从 `qreserve={peer_start,take[19:0]}&~desc_bad` 预扣：P 是启动，不是完成拍。每个静态来源只匹配该源配置的 `{2'b10,signal_num[5:0]}`，没有通知的命令不依赖目标的 CE、ready 或运行状态。代次和目的在配置期间锁住；同代不支持重绑同源或同目标。源端 `accepted/published/acked/returned` 是每代单调轮号，目标只有 16 条静态记录，软件不得提交第 17 次同代通知。独立 24 条前向通道各带 1 位有效和 5 位轮号，站间最宽 144 位；反向 24×(5+5)=240 位分别是最小已送达轮和最小实际消费轮；31 表示空分支，逐站寄存。1 条路由不阻塞另一条；不支持同口乱序 CQ。24 条同时发布有 24 份独立保留位置，无共享消息 FIFO；不据此推断物理频率或面积。

单个合法目的对账，令 A=accepted、S=seen、U=used、R=returned，`(16-A+R)+(A-S)+(S-U)+(U-R)=16`。分别为剩余额度、已扣未入箱、入箱未消费、已消费未返还（含等慢分支）。多播的 ACK 和返还各自取全体目的最小轮号，后者才允许重用容量。重复累计 ACK 不加信用；重复转发已见序号不重复投递。软件需匹配所有普通 WAIT、排除信用/START/窗口环。32 位静态 tag 与同队列兼容原子 tag 必须不同；后者可先到，不占用前者的队首。静态失败 `23` 不产生成功消息，`25` 为信用或顺序错误，`26` 为配置接收者拒绝 receipt，`48` 为包故障。正常清代等待路由退清，故障清段在停止运行并排清生产口后作废旧账；不可让已经隔离、尚未排空的物理通路借清代复用。

产品 `receipt_ready=mq.receipt_ready`，仅配置 CSR 处于 RECEIPT、tag 和 generation 相符且无故障才同时 ACK、计数和发布完成位。重复、错误或没有待收项置错误，需受控清段；软件读 `4134..4148` 不承担 ACK。独立夹具仍可延迟 ACK。普通事件没有原子 receipt。

## 历史追踪与本轮包实现

历史对象 `cd891065618d9431a635337f82e872da3b9d3d7b` **没有**产品同步包执行器。可复查：

```powershell
git show cd89106:sim/filelist.f | rg 'lpu_top|qctl|mem_subsystem'
git show cd89106:rtl/lpu_top.sv | rg 'lpu_mem_hemisphere|qctl'
git show cd89106:rtl/icu/filelist_icu.f | rg 'qctl|mem_subsystem|mxm_subsystem'
git grep -in 'mem_packet_retired' cd89106 -- rtl sim
```

当时主清单只有旧 `rtl/lpu_top.sv` 直接驱动 `lpu_mem_hemisphere`；ICU 独立清单有 controller、endpoint、fabric、global、MEM/MXM 子系统。fabric:61 透传输入，controller:129/165 等位，ICU MEM:237、MXM:174 均来自接口，无驱动者；该历史对象的 sim 无匹配代答。f81b97e 仍透传单比特输入；`program_qctl_tb`、`unified_qctl_packet_tb` 的 ordinal=9 是控制器握手测试，明确不作为产品包执行证明。现产品保留兼容引脚但不采信，半球只将每 Bank 本地执行器退休送到对应 MEM，MXM 不允许包。

加载顺序：先配置 Raw MEM 队列目录、代次和 QCTL opcode 8，operand 是该队列从 1 开始连续的 ordinal（最多 16）。另写 `4180=(ordinal<<8)|QID`，`4184/88/8c` 和 `4190/94/98` 分别按低字先写两个 Raw96，六个字齐后 `419c=1` 提交。头字段 `[1:0]=3,[17:2]=count-1,[33:18]=tag,[49:34]=delay,[63:50]=有符号 stride,[87:64]=reservation-1,[95:88]=06`；续字 `[1:0]=0,[33:2]=MEM Read/Write,[95:34]=0`。解码后存入每 Bank 的 16 项独立 store；校验起末行、代次、顺序。不能把软件表项、头和 QCTL 记录混写。没有绑定的包在到达队首时报故障，不提供无包时的兼容回退。

队首锁住身份后持有该 Bank，原 Native 先排，计算 Context 保留。以 `4180` 选择当前 QID 和 ordinal，向 `41a0` 每向量写一次 `(zero_based_vector<<16)|tag`，同一个 token 不得重放。该 CSR 是同步输入，不是完成输入；主机必须在确认真实数据具备时按计划通知。内部向量通知只有一格，禁止在锁定前或前一向量尚未发射时提交下一份。错代、越序和重复进入故障。身份匹配后按 delay+1 发起，若无实际 Bank 准入则保持。最后一次实际握手且 reservation 已满才登记本地 receipt，下一拍按身份退休；不以命令结束、末 tile、页发布或外部引脚替代。通知在队首之后才可投递，与 CMODEL 允许在任意早期缓存通知有差别；高吞吐外设逐拍投递与自动同步不在这条 CSR 路径的能力内。

本轮独立命令（使用新 scratch 目录）：

```powershell
python -B sim/dist/qctl_run.py D:/LPU-scratch/axi34_close_q01 qctl_transport_tb qctl_csr_tb qctl_dist_tb
python -B sim/dist/qctl_run.py D:/LPU-scratch/axi34_close_q02 qctl_top_tb
python -B sim/dist/qctl_run.py D:/LPU-scratch/axi34_close_q03 qctl_write_tb
```

q01 三个顶层各展开一次均通过。每项证据在对应 `<TB>/attempt1/run.log`。负向包头、错误队列/ordinal/代次、重复/提前/迟到 token、背压、两次同步读行 29→26、延长 reservation 均在 `qctl_transport_tb`；`qctl_dist_tb` 24 源同拍完成，Q0 与 Q207 同一多播路由，16 轮早到时 ACK=16、返还=0、第 17 次被挡，独立 Q1 继续，慢目标最终返还 16。早到原子消息未压住前序普通 WAIT；另查失败生产者未放行。实际顶层结果单列，不据此将独立驱动计作产品执行。

**q02 实测**：`D:/LPU-scratch/axi34_close_q02/qctl_top_tb/attempt1/run.log`，XSim 2023.2，完整 T2/ARM=1、单颗真实 `lpu_top`，通过 CSR 手动启动本地队列（不是 START 全算子程序）。D0 的 DIRECT_LOAD 把 128 位非零样本写入东 Bank0 行 4，队列 0 逻辑周期 0 连排 WAIT31、MEM_PACKET(1)、WAIT35。原外部退休线恒 1。第一项必须见 D0 实际完成，第二项必须等真包退休，第三项在包未退休前就收到 CSR 原子请求。以下为复位释放后从 1 开始的物理拍：

|D0 末 tile 写|WAIT31 消费|包锁有效|包 MEM 读实际发射|W19 两个 64 位片段|协议退休|WAIT35 消费|CSR 接纳|
|---:|---:|---:|---:|---:|---:|---:|---:|
|134|140|142|158|160/161|177|179|180|

逐 tile 数据均与 D0 输入相同；包锁的 35 拍保留期长于数据实际传输。CSR 只计一次，返回 R=178 采用内部从 0 开始的物理计数。此例证明同步读、数据、退休、同周期后继和 receipt。

**q03 实测**：`D:/LPU-scratch/axi34_close_q03/qctl_write_tb/attempt1/run.log`，同为 T2 ARM=1 完整顶层、手动启动 QCTL、旧退休输入恒 1。先用真实顶层 west pin 探测被动传递到 MEM 列 1 的延迟 14 拍，再通过该 pin 给 W20 送两片不同数据，不经层次写入 SRAM。操作对象为东 Bank0 行 27。

|代次、序号|通知/动作|可观测数据|实际协议退休|
|---|---|---|---|
|9、1|通知 129，delay=48，写发射 178|仅 Bank0 置提交位，tile0/1 分别 179/180；W20 不得漏传|204|
|9、2|读发射 212|W19 两片 214/215，逐位核对 128 位输入|222|
|10、1|新写包锁定后提交上一代旧 tag；298 拍采样为 0x48、QID0|无 Bank 命令、无写提交、没有误改下一次回读值|无|
|11、1|软件受控清掉故障代，不复位 SRAM；读发射 367|W19 两片 369/370，原 128 位值保留|380|

q01..q03 合计 5 个用例、5 个快照键、5 次展开。q03 的错误注入是**新代使用旧 tag**，独立 q01 另外测试 generation 不符；不声称无身份的外部请求能在同 tag 重用时自动鉴别新旧。此处的协议退休不是权重页自动可读。未验证软件或 CMODEL 二进制直接装载。

**D0、D1 与 WAIT37**：另据主回归 `D:/LPU-scratch/axi34_close/core1/arm/attempt1/run.log`，同一 T2 ARM DUT、同一 DDR 响应模型，三个独立复位场景。以下差值均从该场景 D0 接纳算起：

|排程|D0 末提交/CQ|D1 接纳|D1 末提交/CQ|WAIT37|
|---|---|---:|---|---:|
|两口独立，仅 D1 通知|28/31|4|32/35|38|
|D0.signal=1 → D1.dep=1 → D1.signal=2 → Q0 WAIT37|28/31|33|61/64|67|
|同链 D0 RRESP 错|无/7 失败|9|无/10 失败|不释放|

串行链比独立发出多 29 拍，全部可定位于 D1 接纳延后 29 拍；两组 CQ1 到 WAIT 均为 3 拍。独立组仅用于成本对照，本例第二口碰巧后完成，不能保证任意 DDR 延迟下都等到两口提交。失败时只发一笔 AR，D1 失败退休，没有伪造成功事件或 MEM 提交。此组计数属于系统回归，不重计到 QCTL 单测。

T4 双颗的对应日志 `D:/LPU-scratch/axi34_close/core1/pair/attempt1/run.log` 中，两节点的独立/串行链均分别为 39/69 拍。D1 接纳相对 D0 由 +4 变 +34，D1 末提交由 +33 变 +63，CQ1→WAIT 保持 3 拍，代价为 30 拍。错误链两节点均在 +7/+10 拍失败退休；末提交和 WAIT 均无。

---

## 历史记录：07a983f → f81b97e（以下均为历史，不用于本轮验收）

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
