# 本地 RTL 连接图册

在本地 Explorer 的「物理拓扑」看已核对的本地顶层。网页直接绘制 Draw.io 矢量节点和连线，不再用 PNG 当画布。滚轮以指针为中心缩放，拖动画布平移；左下角可适配或回到 1:1。悬停会高亮直接连接，点击有入口的图块可下钻；导出菜单仍保留静态图与可编辑源文件。

「功能单元」打开来自原版 main 的 FU 交互阵列：西 MXM/SXM/MEM、中央 VXM、东 MEM/SXM/MXM，保留七个前端及六个相邻 FU 接口。点执行单元进入对应半球的原生查看器，点前端或接口看其说明。从顶层和左栏点击 FU 也直接进入同一实现，不再先绕到 PNG。浏览器后退可返回来源，总图会记住缩放与位置。集群页不复用 main 的旧 Relay 扇出；当前产品 Relay 以本地顶层图为准。FU 详情保留 main 的建模和证据等级，物理分区示意不代表所有 generate 分支都启用。

在 FU 工具栏点「RTL 实例」会定位到当前 filelist 选中的集群子实例（generate 以符号模板表示）。VXM 页的 LUT valid 实参和指令控制器实例取自扫描的包装，不沿用 main 的旧 tie-off 说明。4173 运行后，可用 `python scripts/fu-navigation-smoke.py` 实测七个入口、前端、接口、MEM 分组和缩放；此浏览器回归使用本机 Edge 和 Python Playwright。

总图从 Host、程序装载和搬运控制往下读。Peer/DMA 虚框是阅读分组；底部实框是 `u_fu_subsystems`。东西两侧各有程序 Relay：MEM 在 bank 端口接收，SXM/MXM 使用链尾输出；中央 VXM 的 RAW96 使用东侧旁路。MEM/VXM 前端在各自子系统内，SXM 日历和原生 MXM 发射前端则是集群的队列实例。左右展开的是 generate 模板，并非所有配置的 FU 数量。

- [19 页可编辑图册](connection-atlas/lpu-atlas.drawio)；各页的 PNG 也内嵌该页的 draw.io XML。
- [顶层接线表](connection-atlas/top-bindings.tsv)：逐个读取产品 filelist 选中的模块声明、顶层实例实参及源码行号。表中分别保留显式连接、同名通配连接、显式悬空和省略的端口。
- [BMP 合集](connection-atlas/bitmaps.zip)：和网页 PNG 同一次导出，解压后可单独使用。
- 图中灰色虚框表示端口或对一段 RTL 逻辑的说明；实例出现只说明产品 RTL 存在该路径，不代表所有 generate 分支或特性同时启用。方向为载荷或控制事件的方向；颜色不是 RTL 确认状态。图册描述连接，不是布局布线结果。

## 程序 Relay：分组与实际接线

[每侧程序分发包装](../../rtl/integration/lpu_product_program_relay.sv)各实例化一条 [Relay chain](../../rtl/icu/icu_program_distribute/lpu_program_distribute_relay_chain.sv)。包装传入半球编号和 MXM 数量，未用 ACTIVE_COLUMNS 覆盖链的 MEM 分组参数。图示按当前 52 个活动 slice/半球：1 group = 4 slice × 2 bank；R0–R5 各 2 group（16 bank），R6 只有 G12（8 bank）。S 和 B 均从本半球的 0 起编号。若缩小活动 MEM 配置，固定链端口范围不等于所有 bank 前端均启用。

- 每级按目标 kind 和 bank 范围决定**本地接收或向后转发**；本地 bank valid 是 one-hot。MEM 前端用 `R=queue_gen/16` 选择该级共享的记录，不是向所辖所有 iMEM 广播写入。见[单级路由](../../rtl/icu/icu_program_distribute/lpu_program_distribute_relay.sv)和[产品 MEM 前端](../../rtl/mem/lpu_mem_subsystem.sv)。
- 合法 SXM/MXM 装载记录经过 R0–R6 后走同一链尾端口，再按目标译码。VXM / VXM_RAW96 / PEER_IMEM 不进入七级链。QCTL 使用独立网络，不计入这 14 个程序 Relay。

## RTL 变化后如何更新

1. 在网页「重新扫描 RTL」确认使用本地产品 filelist、top 为 `lpu_top`。若源文件集合或哈希改变，物理图册会提示过期并隐藏旧图，源码层次仍可查看。
2. 核对顶层、相关模块及实际启用条件，更新 [单元及主接口定义](../scripts/atlas-pages.py)；顶层的嵌套、连线和可点击区域在[分层总图布局](../scripts/atlas_top.py)中维护；[生成器](../scripts/build-drawio-atlas.py)校验工作树、文件指纹和实例名；不能替代对信号语义的审核。
3. 在 Explorer 目录执行以下命令，需要 Python/Pillow 及 draw.io Desktop。两个命令成功后刷新 4173。生成器不会修改 RTL，不会启动仿真，也不会上传文件。若在 draw.io 中直接调整布局，请将需要保留的调整回写生成器；重新生成会覆盖导出的图册和位图。

```powershell
python scripts/build-drawio-atlas.py --reviewed
pnpm.cmd build
```

仅在存在本地配置和图册时，Vite 才将资产复制到本地构建。无本地配置的默认公开构建和公共 Snapshot 不引用此图册。

