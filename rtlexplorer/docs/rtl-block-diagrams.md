# 给 Agent 的 RTL 模块框图约定

这套流程用于静态设计图和布局评审。本站的扫描、React Flow 布局和交互未调用此 skill。绘制前先读 [Explorer 可视化规范](visualization-guidelines.md)。

1. **先列证据，再画框。** 核对当前工作树中的顶层实例名、模块定义、端口方向和连接表达式。区分 RTL 实例、顶层端口、人工分组、外部设备。只确认查到的部分，不从图的位置推断芯片布局或 generate 的有效分支。
2. **一页讲清一个问题。** 总览只留跨模块的主接口；仲裁、缓冲、返回排序等细节另做局部图。框标题写功能，下一行写可搜索的实例名。只有实际子实例嵌套在父框中。
3. **先排通路，再摆框。** 把请求端、共享资源、外部接口分列；并列请求端上下对齐。为返回路径留独立通道。箭头表示通道主方向，反向 READY 可省略，但要标明。不要将整个 AXI 画成单向数据流。不混用“实例包含”和“信号连接”两种关系。
4. **本地出图并目检。** 按本地 [drawio skill](../.agents/skills/drawio/SKILL.md) 生成原生 XML，用 draw.io Desktop 导出；保留可编辑源和预览。项目图不要使用上传或在线分享链接。打开最终导出图，检查箭头落点、连线穿框、字号、换行和交叉；能靠交换节点顺序消掉的交叉，不靠颜色补救。

## 可复用样图：共享 AXI

[可编辑源图](examples/shared-axi.drawio)。图基线为 VMODEL `55333e2` 的共享 AXI 通路：

- [顶层接线](../../rtl/lpu_top.sv)：`u_program_axi_read` 和 `u_data` 接入 `u_shared`，后者连接 `m_axi_*` 顶层端口；端口外未假定 DDR 实例。
- [共享主接口](../../rtl/dma_native/lpu_dma_shared_axi.sv)：程序读用 ID 0，数据用 ID 1–7；读地址在此选择，数据写使用独立的 AW/W/B；`u_returns` 处理数据读返回。
- [数据 DMA](../../rtl/dma_native/lpu_dma_data_channel.sv)：`rx`、`tx` 和 `lengths` 是三个 FIFO 子实例。

打开该源图即可编辑实例、连线或标签。静态图不会随 RTL 扫描自动更新；重新绘制时先复核上述三个文件。示例导出命令（在 Explorer 目录执行，输出位置可替换）：

```powershell
& "$env:ProgramFiles\draw.io\draw.io.exe" -x -f png -e -s 1.5 -o "$env:TEMP\shared-axi.png" docs/examples/shared-axi.drawio
```

## Skill 来源

项目本地副本来自 [jgraph/drawio-mcp 官方 Codex skill](https://github.com/jgraph/drawio-mcp/tree/b7941af5541ba45edb72d6db164302294bf6cb40/plugins/codex/drawio/skills/drawio)，固定提交 `b7941af5541ba45edb72d6db164302294bf6cb40`。[Apache-2.0 许可证](../.agents/skills/drawio/LICENSE)。未安装 MCP 服务；本项目的硬件约定与上游 skill 分开维护。
