# MEM packed-v1：12 状态解码、iMEM 归属与回归

工作树：`C:\Users\huazh\Desktop\LPU\lpu_src\FTLPU-VMODEL`。分支：`integration/unified-icu-v1-20261202`。基线 HEAD：`4fcd327b9447b917854177850cf65cd4913e211b`。本轮不切分支、不暂存、不提交、不推送、不综合。

## 两种字不能混读

96 位镜像的**第一字**由软件 runtime 的 `macro_bitstream.hpp` 位域常量、`macro_bitstream.cpp` 的 `encode/decode_icu_queue_control`、`read_control_word` 和真实编译镜像共同核对。紧随其后的字为 LSB-first 的压缩体，**不是重复的控制字**。

| 首字位 | 产品契约 |
|---|---|
| [0] valid | 必须为 1，否则解码故障 1。禁用队列也必须有合法首字。 |
| [1] queue_enable | 1 启用，0 禁用；不是保留位。禁用时不解释后续字，不发 context。 |
| [3:2] mode | 必须为 01（Macro），其他值故障 1。 |
| [27:4] macro_count | 24 位 context 数，不是物理字数，也不是展开后的 issue 数。启用但为零与禁用按同一空队列契约排空。 |
| [95:28] reserved | 必须全零，否则故障 2；优先于 valid/mode，不能被 disable 掩盖。 |

例：`0x17` 为启用、1 个 context，`0x15` 为禁用、字段中仍写 1，`0x07` 为启用、0 个 context。合法空镜像仍需完成物理 LAST 握手。启用且非空、但仅传一个首字，将报截断故障 3。

**执行指令**则是 MEM macro 生成的原生 32 位字（不是上述 96 位首字）。产品执行端支持 opcode 0/1 普通读写、5/6 对角读写；[8:3] 为 stream，[14:9]、[29:28] 为零，row 在 [27:15]，bit 30 保留三拍波前选择，bit 31 只允许用于普通 WRITE 的 preserve。解码器重建 row 时不再抹掉 bit 30。旧 `rtl/core/lpu_isa_decode.sv` 中的 47 位独立 tile 指令接口不是 packed-v1 的首字或当前 native 列接口，本次未改它。

## 硬件变更与边界

- 以 `cd89106:rtl/icu/icu_mem/lpu_mem_macro_decoder.sv` 增量修复，保留原 12 个 FSM 状态。首字决定是否进入 DICT_STORE；空队列或最后一个已接受的 context 转入原有 IDLE 尾部排空。没见 LAST 不置 done；不向 288-bit reservoir 写填充字。普通 refill 留足一个 96-bit 字的空间，OUTPUT_CONTEXT 被阻塞时 payload 保持。LAST/done/fault 直到队列复位。
- `PACKED_MEM_ROW_BITS` 默认 13，合法范围 1..13；初始状态消耗 32+W 位，W 位地址先零扩展为 13 位。字典、escape 的有符号 delta 必须满足 0 ≤ row < 2^W；调度器也按相同上限预检二维展开的四个地址角点，不让一个合法首地址在后续迭代时回绕。
- ba44b5d 的真实 SRAM 写提交、私有 iMEM/fetch 协议和 `lpu_program_prime_window` 保留不变。小镜像必须真正排空；长镜像已有安全前缀可先启动。MEM 前端只将**无错的容量反压**送入前缀判定：调度器因非法 context 拉低 ready 时不算“已预热”，故障与 PRIME 就绪不能同时放行。VXM 的公用 iMEM/fetch 端口没有改动。
- `rtl/icu/icu_mem/` 独占六个同名定义；产品选择 `rtl/mem/lpu_mem_subsystem.sv`，独立 ICU 清单选择 `rtl/icu/icu_mem/lpu_mem_subsystem.sv`。这两个 subsystem 没有合并。MIU 清单递归引用产品清单；VXM LOG 清单原本不含这六个模块，两处均不需要为迁移而改写。

## 文件清单（路径相对于上面的绝对工作树）

| 类别 | 文件 |
|---|---|
| 修改：解码与调度 | `rtl/icu/icu_mem/lpu_mem_macro_decoder.sv`、`rtl/icu/icu_mem/lpu_mem_macro_scheduler.sv`、`rtl/icu/icu_mem/lpu_mem_macro_frontend.sv` |
| 修改：清单 | `rtl/filelist_product.f`；由已有生成器导出的 `sim/filelist.f`、`sim/filelist_program_integrated.f` |
| 修改：测试 | `sim/program_load/program_system_tb.sv`：三拍 READ 和外部 MXM 参数输入共用 stream 1；正例为两者分配不同时间窗，保留原重叠刺激作独立冲突反例。各行 scale/zero 的逐 lane 数值、MEM/MXM 发射次数、重新装载及排空断言不变。 |
| 新增 | `sim/program_load/check_mem_macro_sources.py`、`sim/program_load/mem_packed_rows_tb.sv`、`sim/program_load/mem_macro_flow_tb.sv`、本报告 |
| 删除（均在 rtl/mem/） | `lpu_mem_local_imem.sv`、`lpu_mem_imem_fetch.sv`、`lpu_mem_macro_decoder.sv`、`lpu_mem_macro_scheduler.sv`、`lpu_mem_macro_frontend.sv`、`lpu_mem_local_imem_frontend.sv`、无实例及编译入口的 `lpu_mem_bank_queue.sv` |

## 验证

证据根目录：`D:/LPU-scratch/mem_icu12_1796483693111`。XSim 使用全机共享调度与 D 盘内容寻址快照，各运行的 `attemptN/invocation.json`、`config.json`、`snapshot.txt` 和 `run.log` 记录精确参数、哈希和结果。源归属可用 `py -B sim/program_load/check_mem_macro_sources.py` 复核。

重点场景的判定方法：

1. `unified_mem_prefix_tb`：同一个前端先用 100 个 context 验证短前缀先启动、后续按原时刻继续取指，再用实际编译的 160 字镜像检查每次物理写/取。加 `+DISABLED` 只清首字 bit 1；仍必须读满相同的 160 字，但发射次数必须从 720 变成 0。
2. `mem_macro_flow_tb`：让 288 位储存区恰好填满，阻止输出消费 9 拍，并在此期间保持输入 LAST。要求 payload 不变、不能冒收 LAST，释放后只交付一个 context，且 done 不重复开启输入。`mem_packed_rows_tb` 在一个快照内实例化 W=1/10/13，把每档的最大合法行、正负越界和同一 context 内的地址越界分别检查。最终状态在有效时钟沿采样，不依据测试台撤销 RUN 时同一 delta 中过渡的组合值。
3. `program_system_tb`：普通 READ、合法三拍 READ，以及三拍 READ 和外部参数源重叠三种刺激共用同一快照。后两者分别使用 `+MEM_HOP3`、`+MEM_HOP3 +COLLIDE_PARAM_FEED`；冲突用例要求 MEM 已真实发射、同一流上的冲突被观测到、MXM 未发射、没有假 DONE。没有改动产品日历或黄金值。
4. `miu_system_tb` W1 使用 M=4、T=2、ARM=0，两个指令引擎服务 96-bit MEM 和 128-bit MXM；MEM 打包行宽为 10，后台加载第二槽与第一槽运行必须重叠。这里验证装载、就绪和实际执行，W1 的输出带宽不用作数据平面的持续带宽签核。

### 最终源码的 XSim 实测

| 测试组 | 用例 / 展开配置 | 观测及通过判据 |
|---|---:|---|
| MEM native 控制与指令格式 | 12 / 1 | 12 组运行参数共用一个快照；合法普通 / HOP3 / preserve 发射，非法格式被拒；禁用镜像无误发射。 |
| 私有 iMEM 边沿及短前缀 / 长镜像 | 4 / 2 | 物理末地址可写，越界与错误 strobe 被拒；100 个 context 的首末发射为 C1/C1189。160 字编译镜像启用时在第 218 个物理边沿就绪（已返回 11 字，未解完），共 720 次发射；禁用时在第 327 个边沿读完 160 字后就绪，0 次发射。 |
| 行宽参数、reservoir 及反压 | 2 / 2 | W=1、10、13 的正负边界和非法控制均按预期；288 位满载、输出阻塞和延后 LAST 不丢字、不重复。 |
| Diag 与 MEM subsystem | 4 / 4 | T=2/4 对角读写均核对折返末组及未写行；非法模式被拒。双镜像、长短波前、8 个 tile 读返回及未启用 bank 均符合预期。 |
| 跨 FU、共享 DMA、产品 Top、VXM | 7 / 4 | 原生及五队列 macro 两条计算链均达到 SRF 出口；共享 DMA 产生 2 次程序 AR、24 次数据 AR、42 次 AW 和 42 次 B。Top 正例三段 21 次 AR、各 MEM 队列 3 次发射、MXM 12 行；同流反例在 C15 检出 SR 冲突（位图 0x80，bank/internal 均为零），MXM 尚未发射。VXM 16 个 FP16 黄金值全对。 |
| MIU 产品 W1 | 1 / 1 | M4、T2、ARM0；冷装载 5,188 B、254 拍，目标写口停顿 0%，后台装载重叠和实际翻槽发射检查均通过。 |
| **合计** | **30 / 14** | **30 通过，0 失败。最终 14 次 xelab，每种配置只展开一次。** |

整轮（含诊断版本）实际运行 XSim **39 次**、展开 **21 次**。多出的 9 次运行、7 次展开是源文件或 TB 发生变化后的独立配置；不将中间结果并入最终通过数。中间的三个失败均保留日志：原三拍刺激揭示 SR 冲突；第一次冲突监视器被同拍撤销的 RUN 屏蔽；行宽夹具曾在撤销 RUN 的同一 delta 读取组合 fault。最终分别在原物理冲突边沿和有效采样沿复测，保留所有数据、时间及错误码断言。

**编译与取证：** xvlog 四个入口均退出 0，无重定义：产品 152 文件、集成 152 文件、ICU 清单的 MEM 子集含依赖 13 文件、MIU 系统 155 文件。第一次尝试对 ICU 清单使用仅识别 `//` 的 MIU 清单读取器，因清单的 `#` 注释在启动 xvlog 前退出；已改用能识别该格式的读取器，保留清单原样。四份实际输入在 `compile_filelist_product`、`compile_filelist_program_integrated`、`compile_icu_subset_final` 和 `compile_filelist_system` 下。

MIU 的 `static_check.py` 在最终源码上通过 **83/83 种不同静态展开配置**；脚本映射的 299 个运行条目不计作功能仿真。结果和源散列见 `miu_static_delivery/manifest.json`。供本轮静态检查使用的 pyslang 安装在 D 盘证据目录，没有改动仓库依赖。

最终用例/快照明细：证据目录的 `final_results.json`（按当前源码重新校验 SHA-256）；`before.sha256` 与 `after.sha256` 保留本轮前后散列，其中两份 MEM subsystem、MIU、DMA、Peer、产品顶层和此前 MXM/VXM 改动均未覆盖。没有做综合或 STA。
