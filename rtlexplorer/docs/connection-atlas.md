# 本地 RTL 连接图册

在本地 Explorer 的「物理拓扑」看已核对的本地顶层。网页直接绘制 Draw.io 矢量节点和连线，不再用 PNG 当画布。滚轮以指针为中心缩放，拖动画布平移；左下角可适配或回到 1:1。悬停会高亮直接连接，点击有入口的图块可下钻；导出菜单仍保留静态图与可编辑源文件。

「功能单元」打开来自原版 main 的 FU 交互阵列：西 MXM/SXM/MEM、中央 VXM、东 MEM/SXM/MXM，保留七个前端及六个相邻 FU 接口。点执行单元进入对应半球的原生查看器，点前端或接口看其说明。从顶层和左栏点击 FU 也直接进入同一实现，不再先绕到 PNG。浏览器后退可返回来源，总图会记住缩放与位置。集群页不复用 main 的旧 Relay 扇出；当前产品 Relay 以本地顶层图为准。FU 详情保留 main 的建模和证据等级，物理分区示意不代表所有 generate 分支都启用。

在 FU 工具栏点「RTL 实例」会定位到当前 filelist 选中的半球或中央实例（generate 以符号模板表示）。VXM 页的 LUT valid 实参和指令控制器实例取自扫描的包装，不沿用 main 的旧 tie-off 说明。4173 运行后，可用 `python scripts/fu-navigation-smoke.py` 实测七个入口、前端、接口、MEM 分组和缩放；此浏览器回归使用本机 Edge 和 Python Playwright。

总图从 Host、程序装载和搬运控制往下读。Peer/DMA 虚框是阅读分组；底部虚框是阅读分组；两个半球实框是顶层直属的 `gen_hemisphere[h].u_half`，中央 VXM、QCTL 及全局启动与退休控制均在半球外。东西两侧各有程序 Relay：MEM 在 bank 端口接收，SXM/MXM 使用链尾输出；中央 VXM 的 RAW96 使用东侧旁路。MEM/VXM 前端在各自子系统内，SXM 日历和原生 MXM 发射前端则是各自半球的队列实例。左右展开的是 generate 模板，并非所有配置的 FU 数量。

- [19 页可编辑图册](connection-atlas/lpu-atlas.drawio)；各页的 PNG 也内嵌该页的 draw.io XML。
- [顶层接线表](connection-atlas/top-bindings.tsv)：逐个读取产品 filelist 选中的模块声明、顶层实例实参及源码行号。表中分别保留显式连接、同名通配连接、显式悬空和省略的端口。
- [BMP 合集](connection-atlas/bitmaps.zip)：和网页 PNG 同一次导出，解压后可单独使用。
- 图中灰色虚框表示端口或对一段 RTL 逻辑的说明；实例出现只说明产品 RTL 存在该路径，不代表所有 generate 分支或特性同时启用。方向为载荷或控制事件的方向；颜色不是 RTL 确认状态。图册描述连接，不是布局布线结果。

## 程序 Relay：分组与实际接线

[每侧程序分发包装](../../rtl/integration/lpu_product_program_relay.sv)各实例化一条 [Relay chain](../../rtl/icu/icu_program_distribute/lpu_program_distribute_relay_chain.sv)。包装传入半球编号和 MXM 数量，未用 ACTIVE_COLUMNS 覆盖链的 MEM 分组参数。图示按当前 52 个活动 slice/半球：1 group = 4 slice × 2 bank；R0–R5 各 2 group（16 bank），R6 只有 G12（8 bank）。S 和 B 均从本半球的 0 起编号。若缩小活动 MEM 配置，固定链端口范围不等于所有 bank 前端均启用。

- 每级按目标 kind 和 bank 范围决定**本地接收或向后转发**；本地 bank valid 是 one-hot。MEM 前端用 `R=queue_gen/16` 选择该级共享的记录，不是向所辖所有 iMEM 广播写入。见[单级路由](../../rtl/icu/icu_program_distribute/lpu_program_distribute_relay.sv)和[产品 MEM 前端](../../rtl/mem/lpu_mem_subsystem.sv)。
- 合法 SXM/MXM 装载记录经过 R0–R6 后走同一链尾端口，再按目标译码。VXM / VXM_RAW96 / PEER_IMEM 不进入七级链。QCTL 使用独立网络，不计入这 14 个程序 Relay。

## 两个入口与手动注入

- **`/`：已发布的图册。** 网页读取注入时冻结的 Draw.io、目录和配套只读快照。首页的实例数、FU 下钻、源码位置和基准时间属于这个版本。工作树或扫描缓存变动不隐藏它。最新文件正文请在扫描工作区查看。
- **`/scan`：扫描工作区。** 打开只读缓存；没有缓存时显示首次扫描按钮。确认本地 filelist 和 Top 后点「重新扫描 RTL」（`POST /api/rescan`）。扫描、切换 Top、导入快照都不会发布新图。
- **`/reference`：历史矢量图。** 只读展示独立留存的一整套图。图内链接切换历史图页，不借用新快照的实例、FU 详情或确认状态。

**只更新网页样式或逻辑：** 运行 `pnpm.cmd build`，使用已注入的数据。**只改 RTL：** 在 `/scan` 查看即可，不用动首页。**要替换首页版本：**

1. 在扫描工作区核对快照；更新[单元接口](../scripts/atlas-pages.py)与[顶层布局](../scripts/atlas_top.py)。需要重绘时执行 `python scripts/build-drawio-atlas.py --reviewed`（需 Pillow 和 draw.io Desktop）。已有审核好的图册不必重绘。
2. 在 Explorer 目录运行：
   ```powershell
   pnpm.cmd atlas:inject
   pnpm.cmd build
   ```
   注入器核对 `docs/connection-atlas` 的页、链接和 RTL 指纹是否匹配 `data/architecture-snapshot.json`，然后把图、下载文件和脱敏快照冻结到本机忽略目录 `artifacts/atlas-editions`。校验失败不会切换已注入的版本。普通构建只打包选定版本；内容哈希用于资源地址，避免新网页命中旧图缓存。
3. 刷新 4173。保留旧版本作对照时，先运行 `node scripts/inject-atlas.mjs --archive "<旧图册目录>"`，再构建。目录须包含同一套 manifest、Draw.io、PNG、接线表和位图合集。归档不需要也不伪造匹配的 RTL 快照。

本机发布不改产品 RTL、不会运行仿真，也不会推送到远端。无本地配置的公网构建仍只使用原有脱敏公共 Snapshot，不打包本地图册。

