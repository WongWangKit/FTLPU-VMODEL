# 分布式 AXI｜本轮产品审核入口

基线 main f81b97edfb5d07eeafb803cd8dc6e85e7450b7ed。产品路径只认 rtl/filelist_product.f。
单时钟、四 I、十六 D、四 P；外部 miu_ctrl_i/o、miu_events_o、miu_isolated_o、miu_i*、MIU_MAX_BURST_BEATS 等名称为兼容 ABI，不存在 MIU 交换器或回退开关。
模块映射见工作区 learn/axi_sr_20261213/v34/results/closure01/plan.md。I 侧仍在 ICU。
本轮以 [Native](NATIVE.md)、[QCTL](QCTL.md)、[断言迁移](MIGRATION.md) 及同工作区 v34/CLOSURE.md 为准。

* 新增按 Bank Group 寄存授权，不以 Native idle 单独判阶段可切换。两侧均无旧债才允许开始；旧窗口须先归还或定向撤销，预装未来窗不计旧债。
* 权重页释放的第 24/25 号源只用于描述符依赖。成功释放前检查本槽已预留及寄存中脉冲，满时自动释放保留 watch，手动释放返回 SLVERR。错误页回收无成功事件。独立时基的权重期限不随阶段起点移动。
* Peer 预留在 IDLE→ISSUE/REPORT，不能以描述符出队时刻代替。禁用 QCTL 时不对 D 施加该路信用。TCM 错包不信任原 signal 或 dep。
* 远端整包 Store 回程和 TX64 相加仍有容量瓶颈。新版把 W 释放和当拍合法返回计入下一包，不更改容量、不在 AXI 背压中撤回负载。
* 复现从工作区 learn/axi_sr_20261213/v34 运行 `python -B regress.py units NEW_UNITS` 和 `python -B regress.py core NEW_CORE`，均经共享准入、缓存锁。QCTL 独立产品测试另见 QCTL.md。

* 新增真实 MEM/SRF 可选 WriteTap 的保持、转发和长命令测试：`python -B sim/dist/run.py D:/LPU-scratch/NEW_CELLS cells --tiles 4`，T2 取 2。Peer 最终迟到测试对两端、两 lane 分别强制出现反压，逐拍检查发送数据。完整物理时点见 [审核报告](../../../../learn/axi_sr_20261213/v34/CLOSURE.md)。

---

以下为 **f81b97e 形成时的历史记录**。其中集中授权、外部同步包执行器等描述不再代表当前产品。

# 分布式 AXI v3.4｜产品审核入口

这是固定接线的唯一产品实现。审核对象为未暂存工作树；设计目标见用户方案 §5.1–5.4。此处只记录行为仿真和静态绑定，不代表综合、时序收敛或 §5.5 性能验收。

- [基线、接口、软件转换、原版功能归属](BASELINE.md)
- [I 链、真实装指、ACK、PRIME、MXM/SXM/VXM](LOADER.md)
- [D 口、专家、索引、页与错误码](DATA.md)
- [QCTL、事件、兼容同步及已知限制](QCTL.md)
- 实验索引：工作区 `learn/axi_sr_20261213/v34/`。历史快照和旧 DUT 不在当前编译依赖中。

## 行为级核对

|对象|用例及判据|不覆盖的情形|
|---|---|---|
|I|i_loader_tb 检查连续 128/96 位镜像、未满足依赖、目标反压、错误与地址；bparallel 两例核对四链、4 KiB、每字内容和目的确认。native_chain_tb 以真实 Ring 驱动小容量产品；dist_system_tb 由产品 Direct Push 写四份程序和 QCTL。|未把每个目的、每个故障和每种封包长度做笛卡尔积；双槽影子镜像不支持。|
|主控|dist_control_tb 内 ARM=1，分离 AW/W，D 低半锁 lane，半包复位，CQ 满/回收、错误计数、IRQ、超时、依赖重复、PAGE_FREE 和畸形 TCM RLAST。dist_system_tb 先压入非法 I 命令及等不到依赖的 END，检查两笔失败退休、无 AR、无成功事件，然后清段运行有效工作。|可信 CSR/TCM 与同步时钟是假设；不模拟真实 ARM 软件栈。不自动热回收未知响应。|
|D|ddata_tb 采用可重排、反压的独立存储与真实 D 口，三种信用组合，检查字节、保护区、4 KiB、回绕、跨步、双 Load、通道解耦、错误和 ID 信用。|端口测试中的 Native 回执为记分器模型；真实返回由顶层另测，非所有延迟组合。|
|SR 与 Bank|dist_native_tb 两种 T：预租、无固定间隔、竞争轮转、双完成、第三 Bank 等空槽、末拍边界、撤销、重放、缺 tile 报错。dist_system_tb 先一拍注入不同数据，核对两侧 32 条 SR 的东、西与跨侧返回。随后从实际 Native 发射独立推导每拍每格的 valid、MEM consume、Bank 写入和有序回执，叠加 8 拍普通 SR16 传递，逐格比较。|当前顶层数据例命令集中于 Bank 0–7，独立 Native 用例另测其他距离。未穷举不同列的长 MEM、WriteTap 和各类 FU 非破坏读。规划器必须保证未来的原生使用不会侵犯已发波；硬件不扫描全部消费者。|
|Peer|两颗 T4 顶层，节点数据不同；东西端口互接，向对端发两路，延后 65 或 72 拍才提交接收描述符。双方用 D Store 复读暂存行，并由本地 MEM 指令转发 lane 5 数据至 W19，逐 tile 对比对侧输入。全 SR 原生探针结束后持续检查 W5 无有效写。|两条链路均用东侧发、西侧收，不是所有四口任意方向组合。这里的 consumer 是首个读暂存行的 MEM 发射，非 MXM 完成。|
|权重、专家、索引|ddata_tb 触发独立页回收、读者尾波、同页晚到、缺段、重复/非法计划、跨侧派发、命中、1/8/32/256 段及动态索引和失败。|一次派发一个专家；不支持多个专家乱序并发。自动回收的读者测试为单元驱动；未在完整模型层证明后续读者全部覆盖。|
|QCTL、定向事件|7 个独立 TB，四类控制、边界、多轮、早到、错 tag、自锁、24 路同拍与双侧释放；产品 D0→D1 和 D0→WAIT35。|按唯一静态生产者和有界计数实现；未实现任意分片 join、乱序 ACK 的一般协议及跨域提交树。MEM_PACKET 的真实退休仍依赖外部包执行器，未伪造 ACK。|
|恢复|区分可清段错误、需排空隔离的协议错误。可证明的部分见逐例日志。|无响应上界或未清旧链路时，不能承诺在有限拍内恢复；不支持对旧代无标识响应直接重新准入。|

**物理实现需复审**：窗口/发射跟踪是半球级组合判定，数据使用寄存阵列和索引逻辑；完成通道、配置 mask、旧观测向量与同步释放仍有扇出。不能据此认定面积、长线、组合路径或频率已经满足。每条长流的软件时限、保底配额与轨迹检环也未在编译器落地。接口按 BASELINE.md 受限，不宜当成旧 MIU 的直接二进制替代。

## 独立构建与复现

在 VMODEL 根目录执行，`$out` 每次换全新批次。Windows XSim 入口共用工作区 `learn/vmodel_main_icu_merge_20261201/scripts/v1_admit.py`、`v1_xsim.py`；后者只提供环境、哈希和调度，不从 learn 引入 HDL。每项按机器全局队列放行；不得将下列入口替换成裸 xelab。普通明细位于每项 attempt*/ 下。数值和路由以 TB 断言与 PASS 标志共同判定。

```powershell
$out='D:/LPU-scratch/axi34_review_NEW'
$env:PYTHONPATH='D:/LPU-scratch/axi_sr_pressure/py' # pyslang 12.2.0
python -B sim/dist/audit.py
python -B sim/miu/static_check.py --out "$out/static"
python -B sim/miu/check_historical_roots.py --out "$out/historical"
foreach($n in 'mem_macro_sources','mxm_ownership','sxm_sources','vxm_sources'){python -B "sim/program_load/check_$n.py"}
python -B sim/dist/run.py "$out/pair32" system --pair
python -B sim/dist/run.py "$out/arm16" system --tiles 2 --arm
python -B sim/dist/run.py "$out/control" control
foreach($t in 4,2){python -B sim/dist/run.py "$out/native$t" native --tiles $t}
python -B sim/dist/d_xsim.py "$out/rd24" --tiles 4 --reads 24 --writes 16
python -B sim/dist/d_xsim.py "$out/rd32" --tiles 4 --reads 32 --writes 8
python -B sim/dist/d_xsim.py "$out/rd48" --tiles 2 --reads 48 --writes 32
foreach($test in 'load','relay','overlap'){python -B sim/dist/i_xsim.py "$out/$test" $test}
foreach($m in 'macro','sxm'){
  powershell -NoProfile -ExecutionPolicy Bypass -File sim/program_load/run_fu_chain.ps1 -Build "$out/build_$m" -Results "$out/$m" -Mode $m
}
python -B sim/dist/qctl_run.py "$out/queues"
```

`audit.py` 去除字面量和注释后检查 rtl/sim 声明唯一，并查指定的已删除符号；`static_check.py` 验证有序清单和实际展开的顶层参数、实例数与样例路径。产品库不再混编两个无实例的 ICU 参考子系统，它们仅在 ICU 独立库保留。旧 `program_system_tb`、`shared_dma_system_tb` 是切 MIU 前就失效的单 AXI 历史根，不在支持的回归集合内。旧架构浏览器 JSON、图示与旧 README 不是实际例化证据。未运行 Linux VCS、综合或历史全树所有 TB。

## 最终完整容量 XSim 读数

`D:/LPU-scratch/axi34_01/pair32final/attempt1/run.log`，T4，ARM=0。以下是复位释放后的节点物理拍，含开头的异常恢复与全 SR 探针；不是业务净周期。节点输入按节点编号、端口号和字节位置生成，各方向使用对端的参考数据。

|lane=5|TX 握手|TX CQ|接收信用|目标 Bank1 四 tile 提交|RX CQ|WAIT35|MEM 首发|W19|检查结束|
|---|---:|---:|---:|---|---:|---:|---:|---|---:|
|0 → 1|489|491|490|506–509|513|619|623|625–628|647|
|1 → 0|482|484|483|499–502|506|612|616|618–621|640|

TX CQ 是本地发送退休；信用是对侧接收端握手后的反馈。两者都早于末 tile 提交。WAIT35 依赖 D0，并非接收信用；软件顺序还插入了暂存行 Store 校验和装指，所以不能把提交至消费者间隔都归因于 Peer。日志里 mask 是十六进制：TX/RX 分别按端口 1/3，CQ 按 21/23，Bank1 tile 0..3 对应提交位 4..7。每节点完整交付 18 个 Store，4 个 MEM 消费者发射。每侧分别核对 18/20 个 Native 向量、1592/1712 个有效 cell·拍；overlap=7/8 为 SR16 第一个格子有效且其它数据同时在途的拍数，不是 DDR 利用率。

`arm16/attempt1/run.log` 是 T2、ARM=1 的单顶层链路回接，检查至第 633 拍，34/36 个向量、1276/1336 个有效 cell·拍；只用于 T2 与 ARM 覆盖，双芯片结论仅用上表。首错用例修复前见 `poison_before`；早期 `pair32` 和 `pair32b` 都在第二节点报装指计数为零，同期实际消费者已发射。改成从实例独立连接的顶层 iwrite、iaddr、iwords 口逐字检查，并以控制记录地址 0、程序地址 3..6 区分；强化双节点数据差异和独立轨迹检查后通过。未把早期计数失败归因于 RTL 数据丢失。
