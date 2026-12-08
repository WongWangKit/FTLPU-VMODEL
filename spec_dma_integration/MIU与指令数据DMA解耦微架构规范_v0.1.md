# MIU 与指令/数据/C2C 通路解耦微架构规范（冻结基线版）

> **版本**：v0.3（2026-12-04 · 决策冻结版）  
> **适用仓库**：`lpu_src/FTLPU-VMODEL`（基线分支 `integration/unified-icu-v1-20261202`，HEAD `4fcd327`）  
> **平台参考口径**：LPU32（`T=4`，32 B/向量，500 MHz）与 LPU16（`T=2`，16 B/向量，500 MHz）。**VMODEL 主签核外部存储固定为双通道 DDR4-3200（理论峰值 51.2 GB/s = 102.4 B/cycle，读延迟 35–50 拍，写延迟 25–35 拍）**，暂不建模四通道 DDR4 或 3D-DRAM；**CModel 同步兼顾双通道 DDR4-3200、四通道 DDR4-3200（102.4 GB/s）及更高带宽 3D-DRAM** 用于系统级前瞻探索。  
> **硬性工程边界**：本期**严禁任何规模的综合（含顶层与子模块综合、面积/BRAM/Fmax 综合签核）**，仅做功能正确性与周期级性能仿真；功能级仿真工具链规划从本机 Vivado XSim 迁移至 **Synopsys VCS + Verdi（本地 WSL 部署）**，部署评估见 [VCS_Verdi_WSL本地部署调研报告.md](../VCS/部署文档/VCS_Verdi_WSL本地部署调研报告.md)。

---

## 1. 核心结论与冻结目标

在当前 `FTLPU-VMODEL` 顶层实现中，外部带宽利用率偏低与指令/数据通路相互阻塞并非单一原因造成，而是由 **“单物理 AXI 主口天花板 + 指令停等单拍读 + 片上 MEM Wave 逐向量停等 + 全局 Epoch 强互锁 + Host 控制面字段复接”** 共同叠加导致。

本规范提出以 **参数化每 LPU 独立 MIU（Memory-Interface-Unit）** 与 **四平面正交解耦（Control / Instruction / Data / C2C-Peer）** 为核心的新微架构，已冻结以下顶层目标与边界：

1. **全链路参数化多主口架构（默认 6 口，`4/6/8` 可配）**：单 LPU 通过 MIU 实例化 **`MIU_AXI_PORTS` × 256-bit AXI4 Master**（默认 **`M = 6`**，500 MHz 聚合读峰值 **96.0 GB/s**；支持 **`M ∈ {4, 6, 8}`** 对应 **64 / 96 / 128 GB/s**，最终产品端口数由功能/周期级仿真扫参敲定）。参数从单一配置包向下严格贯通至 **I-DMA/D-DMA 通道数、两级切换网络、非 2 的幂次端口路由、AXI ID 分域、按端口缩放的 RX 重排缓冲、片上 MEM Wave 并发流数及 CSR 自发现寄存器**，确保参数真正驱动底层硬件行为。
2. **默认 `D:I = 4:2` 与动态弹性调度**：默认 `M = 6` 下稳态配额为 **`4D : 2I`**（64 GB/s 数据保底 + 32 GB/s 指令保底），冷装载切至 **`2D : 4I`**（或 `1D : 5I`），纯权重爆发通过 **空闲借用（Work-Conserving）** 跑满 `6D : 0I`。模式切换基于端口许可掩码（**≤ 2 拍零排空切换**）。
3. **MEM Wave 并发流硬封顶 10 流/半球**：每半球流水化 Wave 注入器按 **`W_PER_HEM = min(10, 2 * MD0)`** 派生（`M=4→6`、`M=6→8`、`M=8→10`），单向最高 20 流（80 GB/s），每半球强制保留至少 22 条 SR 流供计算核使用，高并发下依靠 R/W 全双工释放外部端口带宽。
4. **Phase 2 直接落地四平面解耦与 iMEM 双槽（Ping-Pong）**：拆分独立 MMIO 窗口与参数化 Descriptor Ring，用显式 **Event / QCTL 同步原语** 取代全局隐式互锁；**在 Phase 2 同步为 MEM/MXM iMEM 引入双槽（Ping-Pong）**，实现“当前段运行 + 下一段后台静默装载预热”。
5. **ARM 控制核双主线编译选项**：顶层提供 **`ENABLE_SOC_ARM_CTRL`（默认 `1'b0`）**，并行推进“无 ARM 独立部署主线（`0`，**作为功能验证与仿真基准**）”与“SoC ARM 调度精简主线（`1`）”，两主线共用同一套固定 8-Slot AXI4-Lite 控制面 ABI。
6. **存储建模与无综合红线**：VMODEL 专注双通道 DDR4-3200（51.2 GB/s）功能与周期仿真，CModel 扩展覆盖四通道 DDR4 与 3D-DRAM；在顶层具备全量大规模推理负载能力前，**不做任何规模综合**。

---

## 2. 现状痛点定量审计（基于 RTL 实证）

### 2.1 一处先决事实澄清：当前 Data DMA 如何写入 MEM

基于 `rtl/dma_native/lpu_dma_mem_wave.sv` 与 `rtl/core/lpu_hemisphere.sv` 实证：
- 当前 RTL 中，Data DMA **并不依赖** MEM iMEM 指令将 SR 中的数据搬入 MEM SRAM；`u_mem_wave` 在向 West SR 注入 tile 载荷的同时，直接于到达拍（`travel_left == 1`）驱动目标 bank 的原生命令口 `cmd_valid[bank]` / `cmd` 完成 SRAM 写入。
- Data DMA 之所以表现为“与指令通路强耦合”，真正原因在于其**准入控制与生命周期被绑定在程序 Epoch、静态日历绑定边界和全局 `axi_idle` 上**（见 §2.3）。

### 2.2 四层带宽漏斗分析（为何 DDR4 带宽利用率极低）

按 500 MHz LPU32 对比双通道 DDR4-3200（**51.2 GB/s = 102.4 B/cycle**），当前 RTL 从外到内存在四层串联瓶颈：

| 层级 | 当前 RTL 模块与关键约束 | LPU32 有效吞吐上限 (@500 MHz) | 占双通道 DDR4 比例 | 根因定位 |
|---|---|---:|---:|---|
| **L0 外部物理口** | `u_shared`：单 256-bit AXI4 Master（LPU16 为 128-bit） | **16.0 GB/s**（LPU16: 8.0 GB/s） | **31.25%**（15.6%） | 物理位宽硬天花板；指令读与数据读共用单一 `AR/R` |
| **L1 指令 AXI 读前端** | `u_program_axi_read`：`arlen_o=0`，`ADDR→DATA→RESP`；`u_shared` ID 0 限 1 笔在途 | **~0.35–0.44 GB/s** | **< 0.9%** | **32 B 单拍停等（outstanding=1）**，每 32 B 承担一次 35–50 拍 DDR 延迟 |
| **L2 指令重组与分发** | 单 `u_reassembler`（每拍最多吐 1 字：12 B / 16 B）→ 单 `u_distributor` | **6.0–8.0 GB/s** | **11.7%–15.6%** | 即使前端扩宽为多口 AXI，单路 128-bit 重组器仍会形成下游汇聚瓶颈 |
| **L3 数据 DMA 引擎** | `u_data`：单活动描述符，最大 16 拍 burst，ID 1..7 共享单一 RX/TX FIFO | AXI 侧峰值 **~12–14 GB/s** | **~25%** | 单活动描述符无法并发隐藏切段/索引取址/专家表查表空泡；跨步拆单拍 |
| **L4 片上 MEM Wave 出口** | `u_data`（`waiting<=1` 等 `mem_ret`）+ `u_transport_native_router` + `u_mem_wave`（`ready=!live && !ret`） | **~0.76–1.78 GB/s**（均 **~1.07 GB/s**） | **~2.1%** | **最隐蔽的致命瓶颈**：每个 32 B 向量须等待整趟 SR 飞行与提交（`16 - col + T + 1 = 9~21` 拍，均约 15 拍）；128 槽 RX FIFO（4 KiB）写满后立即将 AXI 读反压至 ~1 GB/s |

> **关键工程结论**：如果仅把外部 AXI Master 扩到 `4 / 6 / 8` 个而不联动改造 **L1（指令停等读）**、**L2（单路重组分发）**、**L3（单描述符数据通道）** 与 **L4（逐向量停等 MEM Wave）**，实际系统吞吐仍将被锁死在 **~0.4 GB/s（指令）** 和 **~1.1 GB/s（数据）**。

### 2.3 通路耦合、Host 字段混用与 HOL 阻塞清单

1. **物理总线与故障域耦合（`lpu_dma_shared_axi.sv`、`lpu_top.sv`）**：
   - 指令读（ID 0）与数据读（ID 1..7）共享单 `AR/R` 通道；数据突发填满 DDR 请求队列（`Q=384`）时，指令读遭遇显著尾延迟（HOL Blocking）。
   - `dma_isolated_o` 隔离整个共享物理口；`program_fault_o`（`lpu_top.sv` L567）将 `desc_failed`、`bg_abort`、`dma_isolated_o` 直接并入程序故障域，数据侧单笔异常即终止整代程序执行。
2. **全局生命周期强互锁（`lpu_transport_control.sv`、`lpu_program_epoch_control.sv`）**：
   - `axi_idle` 要求 `peer_epoch_clear && pidle && !ex_busy && !dma_busy_o && !page_pending && !page_armed`，程序重装（`program_reload_ack_o`）被迫等待所有数据搬运与 Peer 链路排空。
   - 普通数据 DMA（`bg=0`）的 `data_enable` 要求 `!program_running_o && !start_wait && !program_start_request_i`，程序运行期间禁止普通数据 DMA 准入。
   - 程序启动 `start_permit` 硬依赖 `!dma_busy_o`，任意在途数据 DMA（哪怕访问无关 bank）都会阻塞程序启动。
   - `load_permitted` 要求 `bind_boundary`（`!program_running_o && endpoint_execution_drained && !bg_active`），且 iMEM 为单槽结构，无法实现运行期后台预装下一段指令。
3. **Host 控制面端口混用与语义重叠（`lpu_top.sv` L39–177）**：
   - 顶层暴露 6 组平铺原始接口（`program_command_write_*`、`dma_desc_*`、`dma_bg_command_i[543:0]`、`expert_*`、`dma_page_*`/`qctl_*`、`peer_cmd_*`），无统一地址空间。
   - 多个子系统直接复接同一 Host 输入字段：例如 `u_expert` 借用 `dma_bg_command_i` 作模板、借用 `dma_page_mask_i` / `dma_page_event_tag_i` 作完成通知（`lpu_top.sv` L282–287、L542–548）；`issue_valid` 在 `ex_busy` 时强行覆盖 `dma_desc_valid_i`。
4. **Peer / C2C 寄生在指令与数据热路径上（`lpu_peer_subsystem.sv`、`lpu_transport_native_router.sv`）**：
   - Peer 数据搬运与 DDR Data DMA 共用单一 `u_transport_native_router` / `u_mem_wave` 出口。
   - Peer 指令镜像（`PROGRAM_PEER_IMEM`）直接旁路挂载在东侧程序分发口 `endpoint_load[0]` 上，造成控制面边界不清。

---

## 3. 新架构总览与微架构图

### 3.1 LPU 内部四平面解耦与参数化 MIU 顶层微架构（默认 `M=6`, `D:I=4:2`）

```mermaid
flowchart TB
    subgraph CTRL["控制面入口 (AXI4-Lite Slave · 固定 8-Slot ABI · ENABLE_SOC_ARM_CTRL=0/1)"]
        CSR_GLB["0x0000 Global & MIU CSR\nMIU_CAPABILITY(M/ND/NI/W/SLOTS/ARM) / Mode / Mask[M-1:0] / PMU"]
        CSR_I["0x1000 I-Plane CSR\nNI 路 I-Ring Doorbell (默认 4 路) / Dual-Slot Ping-Pong 控制"]
        CSR_D["0x2000 D-Plane CSR\nND 路 D-Ring Doorbell (默认 6 路) / Lease / Expert"]
        CSR_P["0x3000 P-Plane CSR\nC2C Peer Ring / Credit / Link"]
        CSR_SYNC["0x4000 Sync & Event Matrix\n跨平面显式事件 / QCTL 门控"]
    end

    subgraph IPLANE["Instruction Plane (NI 参数化 · 默认 NI=4 · 独立故障域)"]
        IFETCH["I-Desc Fetcher\n(含 slot_id=0/1 后台预装控制)"]
        IDMA_E["East I-DMA[0..NI/2-1]\nINCR32 / Out>=16/ch (默认 2 路)"]
        IDMA_W["West I-DMA[0..NI/2-1]\nINCR32 / Out>=16/ch (默认 2 路)"]
        REASM_E["East NI/2 路 256b 重组+分发"]
        REASM_W["West NI/2 路 256b 重组+分发"]
    end

    subgraph DPLANE["Data Plane (ND=M 参数化 · 默认 ND=6 · 独立故障域)"]
        DFETCH["D-Desc Fetcher\n(Direct / Indexed / BG Weight / Expert)"]
        DDMA_E["East D-DMA[0..ND/2-1]\nINCR32 / Out>=16/ch (默认 3 路)"]
        DDMA_W["West D-DMA[0..ND/2-1]\nINCR32 / Out>=16/ch (默认 3 路)"]
        WT_CAL["Weight Window & Expert Table\n(ARM_CTRL=0 全自主 | ARM_CTRL=1 精简直通)"]
    end

    subgraph PPLANE["C2C / Peer Plane (独立互连平面)"]
        P_ENG["Peer TX/RX Engine\n独立信用/重传/专用 SR 槽位"]
    end

    subgraph MIU["Memory-Interface-Unit (MIU · M=4/6/8 参数化 · 默认 M=6)"]
        SCHED["动态带宽调度器 (位宽=[M-1:0])\nSteady 4D:2I / Boot 2D:4I / Burst 6D:0I\n保底掩码 + 空闲借用 + Credit-Aware 选口"]
        XBAR["两级流水切换网络 (2+NI+ND)-to-M\nStage1 平面分组 -> Stage2 每口 O(1) 仲裁\n独立 Plane RX 缓冲 (按 M 线性扩容)"]
        AXIP["M x 256-bit AXI4 Master\nM_AXI[0..M-1] (默认 6 口 = 96 GB/s)"]
    end

    subgraph EXEC["执行阵列 (East + West Hemispheres + Central VXM)"]
        IMEM_E["East Dual-Slot iMEMs + 并行 Relay\n(Slot A 执行 / Slot B 后台预装)"]
        IMEM_W["West Dual-Slot iMEMs + 并行 Relay\n(Slot A 执行 / Slot B 后台预装)"]
        WAVE_E["East Pipelined Multi-Wave\nW_PER_HEM=min(10, 2*MD0) 流 (硬封顶 10 流)"]
        WAVE_W["West Pipelined Multi-Wave\nW_PER_HEM=min(10, 2*MD0) 流 (硬封顶 10 流)"]
        MEM_E["East Native MEM / SRF"]
        MEM_W["West Native MEM / SRF"]
        QCTL["QCTL + Event Fabric"]
    end

    CSR_I --> IFETCH
    IFETCH --> IDMA_E & IDMA_W
    IDMA_E --> REASM_E --> IMEM_E
    IDMA_W --> REASM_W --> IMEM_W

    CSR_D --> DFETCH
    WT_CAL -.-> DFETCH
    DFETCH --> DDMA_E & DDMA_W
    DDMA_E --> WAVE_E --> MEM_E
    DDMA_W --> WAVE_W --> MEM_W

    CSR_P --> P_ENG
    P_ENG <--> WAVE_E & WAVE_W

    IDMA_E & IDMA_W <--> XBAR
    DDMA_E & DDMA_W <--> XBAR
    IFETCH & DFETCH -.-> XBAR
    CSR_GLB --> SCHED --> XBAR
    XBAR <--> AXIP

    CSR_SYNC <--> QCTL
    IDMA_E & IDMA_W -. "Signal I_SLOT_READY" .-> QCTL
    DDMA_E & DDMA_W -. "Signal PAGE_READY" .-> QCTL
    P_ENG -. "Signal PEER_READY" .-> QCTL
    QCTL -. "Release WAIT_EVENT" .-> IMEM_E & IMEM_W
```

### 3.2 MIU 内部参数化两级切换与仲裁微架构（适配 `M = 4 / 6 / 8`）

```mermaid
flowchart LR
    subgraph CLIENTS["片内逻辑客户端 (2 + NI + ND 路 · M=6 时为 12 路)"]
        C_DESC["Desc Fetch (2 路)\nI-Desc / D-Desc 最高优"]
        C_I["I-DMA Pool (NI 路)\nM=4:2 | M=6/8:4"]
        C_DE["East D-DMA (ND/2 路)\nM=4:2 | M=6:3 | M=8:4"]
        C_DW["West D-DMA (ND/2 路)\nM=4:2 | M=6:3 | M=8:4"]
    end

    subgraph MIU_CORE["lpu_miu #(MIU_AXI_PORTS=M, MD0, MI0)"]
        subgraph ALLOC["参数化动态调度与非 2 幂选口"]
            CFG["CSR Profile & Bitmask[M-1:0]\nSteady MD0:MI0 / Boot / Auto"]
            MON["水位与饥饿监测\ni_pending / d_slack / inflight[p]"]
            PICK["活跃口路由器 (K=popcount(active))\n模式0: Credit-Aware 最轻负载选口\n模式1: 精确折叠 mod-K 地址交织"]
            CFG --> PICK
            MON --> PICK
        end

        subgraph STAGE1["Stage 1: 平面内聚合与亲和分派"]
            G_I["I-Plane 入口分发\n(支持任意 K<=M 活跃口)"]
            G_D["D-Plane 亲和分组\n(每组绑定端口子集 + 借用旁路)"]
        end

        subgraph PATHS["Stage 2: genvar p=0..M-1 物理端口切片 (每口 O(1) 扇入)"]
            P0["Port 0 Slice (默认 D)\n固定 4-to-1 仲裁 + ID分域\nRX池: 4KB(D)+2KB(I)+0.5KB(C)"]
            P1["Port 1..MD0-1 Slices (默认 D)\n各自独立隔离 port_isolated[p]"]
            PM["Port MD0..M-1 Slices (默认 I)\nI 保底优先 + D 空闲借用"]
        end

        subgraph REORDER["分平面顺序回归 (跨口乱序重排)"]
            RO_I["I-Plane Reorder[0..NI-1]\n(独立于 D 平面, 零 HOL)"]
            RO_D["D-Plane Reorder[0..ND-1]\n(独立于 I 平面, 零 HOL)"]
        end
    end

    subgraph EXT["外部存储后端"]
        DDR["VMODEL 签核基准: 2ch DDR4-3200 (51.2 GB/s)\nCModel 探索可扩展: 4ch DDR4 / 3D-DRAM"]
    end

    C_I --> G_I
    C_DE & C_DW --> G_D
    PICK -. "端口目标与许可掩码" .-> G_I & G_D
    C_DESC & G_I & G_D --> P0 & P1 & PM
    P0 & P1 & PM <--> DDR
    P0 & P1 & PM --> RO_I & RO_D
    RO_I --> C_I & C_DESC
    RO_D --> C_DE & C_DW
```

### 3.3 SoC 子系统与双主线编译架构（`ENABLE_SOC_ARM_CTRL = 0 / 1`）

```mermaid
flowchart TB
    HOST["External Host / Verification TB\n(主线 A 仿真验证基准入口)"]

    subgraph SOC["LPU SoC Subsystem"]
        subgraph CP["Control Complex (主线 B: ENABLE_SOC_ARM_CTRL=1 时启用)"]
            ARM["ARM Control Core\n读取 MIU_CAPABILITY 自发现配置\n接管 MoE 选专家 / 权重页租约 / MIU 策略切换"]
            TCM["Local SRAM / TCM\n指令段表 / 专家路由表 / Ring 元数据"]
            ARM <--> TCM
        end

        CTRL_BUS["AXI4-Lite Control Interconnect (固定 8-Slot ABI)"]
        MEM_NOC["High-BW Memory NoC (M x 256b per LPU · 默认 6x256b)"]
        DDR_MC["Dual-Channel DDR4-3200 Controller\n(VMODEL 51.2 GB/s 签核基准)"]

        subgraph LPU0["LPU 0 #(MIU_AXI_PORTS=M, ENABLE_SOC_ARM_CTRL=0/1)"]
            L0_CSR["AXI-Lite CSR\n(I/D/P/MIU/Sync)"]
            L0_CORE["I-Plane(NI, Dual-Slot) / D-Plane(ND) / P-Plane / Wave(<=10/hem)"]
            L0_MIU["MIU (M x 256b AXI4 Master)"]
            L0_CSR --> L0_CORE <--> L0_MIU
        end

        subgraph LPU1["LPU 1 (多核扩展)"]
            L1_CSR["AXI-Lite CSR"]
            L1_CORE["I-Plane / D-Plane / P-Plane / Exec"]
            L1_MIU["MIU (M x 256b AXI4 Master)"]
            L1_CSR --> L1_CORE <--> L1_MIU
        end
    end

    HOST -- "主线 B: Task Graph Doorbell" --> ARM
    HOST -- "主线 A (默认验证基准): 直驱 AXI4-Lite" --> CTRL_BUS
    ARM -- "写 I-Ring / D-Ring Doorbell\n(绝不搬运大块载荷)" --> CTRL_BUS
    CTRL_BUS --> L0_CSR & L1_CSR
    L0_MIU & L1_MIU <--> MEM_NOC <--> DDR_MC
    L0_CORE <-- "Direct C2C Peer Link" --> L1_CORE
```

---

## 4. 问题一详细方案：全链路参数化 MIU 与带宽饱和设计

### 4.1 单源参数化体系与底层硬件联动契约（杜绝伪参数化）

所有参数收口在单一配置包 `lpu_miu_cfg_pkg.sv`（并在 `lpu_top` / `lpu_miu` / `lpu_dma_*` / `lpu_program_*` 间显式传递，CModel 同步生成同名配置头）。任何未在底层 datapath/arbiter/buffer 消费的空参数禁止引入。

#### A. 主参数（Primary Parameters）

| 参数名 | 默认值 | 合法集合 / 编译期约束（`$fatal` 校验） | 说明 |
|---|---:|---|---|
| `MIU_AXI_PORTS` (`M`) | **6** | `{4, 6, 8}`（须为偶数且 `2 ≤ M ≤ 8`） | 单 LPU 物理 AXI4 Master 数量；由仿真扫参最终定型 |
| `MIU_DEFAULT_D_PORTS` (`MD0`) | **4** | `1 ≤ MD0 < M`（`M=4→3`, `M=6→4`, `M=8→6`） | 稳态 `MODE_STEADY_RUN` 默认 Data 保底端口数 |
| `MIU_DEFAULT_I_PORTS` (`MI0`) | **2** | `MI0 = M - MD0`（`M=4→1`, `M=6→2`, `M=8→2`） | 稳态 `MODE_STEADY_RUN` 默认 Instruction 保底端口数 |
| `MIU_AXI_DATA_WIDTH` (`AW`) | **256** | 固定 `256` bit（32 B/beat） | LPU32 与 LPU16 外口均固定 256-bit（LPU16 内部 2:1 拼拆） |
| `MIU_MAX_BURST_BEATS` | **32** | `{16, 32, 64}`（4 KiB 边界自动切分） | 单笔突发上限，同时决定抢占等待上限与 RX 预约粒度 |
| `MIU_TARGET_BDP_CYCLES` | **64** | `≥ 35`（覆盖 DDR4 延迟 + 抖动） | 驱动单口 RX/重排缓冲深度计算 |
| `WAVE_MAX_STREAMS_PER_HEM` | **10** | 硬封顶 `≤ 10`（冻结约束） | 每半球 MEM Wave 最大并发 SR 流数，确保 ≥ 22 条 SR 流留给计算核 |
| `ENABLE_IMEM_PINGPONG` | **1'b1** | `{1'b0, 1'b1}`（Phase 2 默认启用） | MEM/MXM iMEM 双槽（Ping-Pong）编译开关 |
| `ENABLE_SOC_ARM_CTRL` | **1'b0** | `{1'b0, 1'b1}`（**验证/仿真默认 `0`**） | `0`=无 ARM 全自主独立主线；`1`=SoC ARM 接管调度精简主线 |

#### B. 派生硬件参数与底层结构联动表（`M = 4 / 6 / 8` 对照）

修改 `M` / `MD0` / `MI0` 时，以下硬件结构通过 `localparam` 与 `generate` 自动重构，确保每条数据通路与仲裁路径真正匹配：

| 派生硬件参数 / 结构 | 派生公式（单一真源） | `M = 4` (`3D:1I`) | **`M = 6` (`4D:2I`, 默认)** | `M = 8` (`6D:2I`) | 对底层硬件行为的实际影响 |
|---|---|---:|---:|---:|---|
| 外部聚合读峰值 (@500 MHz) | `M × 16.0 GB/s` | 64.0 GB/s | **96.0 GB/s** | 128.0 GB/s | 物理 `M_AXI[0..M-1]` 接口与 `genvar` Port Slice 数 |
| Data DMA 通道数 `ND` | `ND = M`（东西各 `M/2`） | 4（2E+2W） | **6（3E+3W）** | 8（4E+4W） | 满借用（`M` 口全给 D）时内部入口总宽 = 外口总宽，无汇聚瓶颈 |
| Instruction DMA 通道数 `NI` | `(M == 4) ? 2 : 4`（东西各 `NI/2`） | 2（1E+1W） | **4（2E+2W）** | 4（2E+2W） | 冷装载期东/西并发取指能力：`32 / 64 / 64 GB/s` |
| 每半球指令重组分发路数 `REASM_PER_HEM` | `NI / 2`（每路 256b 进，2 字/拍出） | 1 路（24–32 GB/s） | **2 路（48–64 GB/s）** | 2 路（48–64 GB/s） | 防止 `M=6/8` 下多口 I-DMA 被下游单路重组器堵死 |
| 每半球流水 MEM Wave 并发流 `W_PER_HEM` | **`min(10, 2 × MD0)`（硬封顶 10 流）** | 6 流（全芯 12 = 48 GB/s） | **8 流（全芯 16 = 64 GB/s）** | **10 流（全芯 20 = 80 GB/s 单向）** | 单流 `II=T` 拍 = 4 GB/s；`M=8` 下每半球至少保留 22 条 SR 流给计算核，超 80 GB/s 由 R/W 全双工释放 |
| 切换网络维度 `(2+NI+ND)-to-M` | 两级流水切换（Stage1 分组 + Stage2 每口小扇入） | `8-to-4` | **`12-to-6`** | `14-to-8` | Stage 2 每物理口保持 O(1) 组合扇入，面积按 O(M) 线性扩展 |
| MIU 片上 RX/重排总缓冲 | `M × (4 KB_D + 2 KB_I + 0.5 KB_C)` | 26 KiB | **39 KiB** | 52 KiB | 每口恒定 `128(D)+64(I)+16(C)` beats ≥ 2× 单口 BDP，扩容不缩水 |
| 单平面最大在途突发数 | `M × 8`（每口每活跃通道 8 Slot） | 32 突发 | **48 突发** | 64 突发 | 在途深度随端口数线性扩展，隐藏多通道 DDR 乱序延迟 |
| 调度与隔离掩码位宽 | `[M-1:0]` | 4 bit | **6 bit** | 8 bit | 真实生成 `M` 位配额掩码、借用掩码、隔离掩码与 PMU 计数器 |

> **关键设计说明（两级切换网络防扇入膨胀）**：MIU 强制采用 **Stage 1（I-Pool 聚合 + D 半区亲和分派，带流水寄存）→ Stage 2（每个物理口 `Port[p]` 仅做固定 4-to-1 小扇入仲裁：Desc / I-Pool / 本半区 D / 跨半区借用 D）**，避免 `M = 6/8` 时单拍全连接 256-bit Crossbar 带来的组合扇入与布线爆炸。

### 4.2 参数化动态端口分配与非 2 的幂次选口机制

#### A. 参数化动态模式表（`M = 4 / 6 / 8` 统一语义）

所有模式均以硬件参数 `(M, MD0, MI0)` 自动生成复位默认掩码 `[M-1:0]`，同时支持软件/ARM 通过 CSR 覆写任意合法划分：

| 调度模式 | 通用规则 (`D : I`) | `M = 4` | **`M = 6`（默认）** | `M = 8` | 借用与抢占行为 |
|---|---|---:|---:|---:|---|
| `MODE_STEADY_RUN`（默认） | `MD0 : MI0` | `3 : 1` | **`4 : 2`** | `6 : 2` | I 空闲时 D 借满全部 `M` 口；I 到来时在保底 `MI0` 口上 ≤1 突发抢回 |
| `MODE_BOOT_LOAD` | `(M - min(M-1, 2*MI0)) : min(M-1, 2*MI0)`（`M=4` 特化 `1:3`） | `1 : 3` | **`2 : 4`**（可配 `1:5`） | `2 : 6`（可配 `4:4`） | 冷装期 I 占主导；I 装完或空泡拍 D 自动借用剩余口预热首层权重 |
| `MODE_BALANCED` | `(M/2) : (M/2)` | `2 : 2` | **`3 : 3`** | `4 : 4` | 双向空闲借用，适合高频换段 + 中等权重流混合场景 |
| `MODE_WEIGHT_BURST` | `M : 0`（保留 `Desc` 高优通行） | `4 : 0` | **`6 : 0`** | `8 : 0` | 全部物理口服务 D-DMA，I-DMA 仅在切出或超时防饿死时获得最低保底 |
| `MODE_AUTO_DYNAMIC` | 基础 `MD0 : MI0`，水位触发自动向 `MODE_BOOT_LOAD` 借口（仅 `ENABLE_SOC_ARM_CTRL=0` 启用硬件自动触发；`=1` 时由 ARM 写 `MIU_MODE` 控制） | `3:1 ↔ 1:3` | **`4:2 ↔ 2:4`** | `6:2 ↔ 2:6` | 实时监测 `i_pending_bytes > HI_WM(MI0)` 或 `i_starve_cnt > TH` 自动增配 I 口，回落 `< LO_WM` 自动归还 |

#### B. 针对非 2 的幂次端口数（如 `M=6`、`K=3/5/6/7`）的真实硬件路由

MIU 选口器基于实时健康活跃端口集 `active_mask[M-1:0] = eligible_mask & ~port_isolated`（活跃数 `K = $countones(active_mask) ∈ [1..M]`）运行，提供两种可配硬件模式：

1. **Mode 0 — Credit-Aware Least-Loaded Picker（默认，强烈推荐）**：
   - 在 `active_mask` 置位且具备目标平面 RX 预留额度的端口中，实时选取**在途拍数 `port_inflight_beats[p]` 最小**的健康端口（平票由轮转指针 `rr_ptr` 打破）。
   - 天然均匀覆盖任意 `K ∈ {1..8}`（包括 `K=3, 5, 6, 7`），且在 DDR Bank 拥堵或单口故障隔离时自动绕行快端口。
2. **Mode 1 — Exact Folded-Modulo Address Striper（确定性交织模式）**：
   - 按 `idx = (addr >> STRIPE_SHIFT) % K`（粒度 256 B / 512 B / 1 KiB）映射至 `active_mask` 第 `idx` 个置位口；硬件以轻量折叠求余电路实现（无除法器），便于 DDR Channel 绑定与对拍仿真。

**零排空切换保证**：模式变更仅更新新 AR/AW 的 `eligible_mask[M-1:0]`，已在途 R/B 响应凭 AXI ID 自动回到原客户端，切换延迟 **≤ 2 cycles**。

### 4.3 参数化 AXI ID 空间规划与跨平面零 HOL 阻塞

每个物理口 `M_AXI[p]` 的 8-bit `ARID / AWID` 固定划分如下（统一覆盖 `M = 4 / 6 / 8`）：

| `ID[7:6]`（Plane 域） | `ID[5:3]`（引擎子通道，3 bit） | `ID[2:0]`（本口突发 Slot，3 bit） | 归属与并发容量 |
|---|---|---|---|
| `2'b00` | `000`=I-Desc, `001`=D-Desc | `0..7` | 描述符预取通道（最高优，独立返回缓冲） |
| `2'b01` | `000..011`=I-DMA Ch0..Ch3（实际例化 `0..NI-1`） | `0..7` | 指令 DMA 读通道；跨 `K` 个活跃口时单通道并发 = `8×K` 突发 |
| `2'b10` | `000..111`=D-DMA Ch0..Ch7（实际例化 `0..ND-1`） | `0..7` | 数据 DMA 读写通道；全平面总在途突发随 `M` 扩展至 `8×M`（32/48/64） |
| `2'b11` | 保留 | 保留 | 调试/自检/未来扩展 |

**防 HOL 阻塞与故障隔离铁律**：
- **预留先于发 AR**：每个 Port Slice 维护独立的 `D / I / Desc` RX 信用计数器；只有目标平面在本口拥有完整突发槽位时才允许发 AR，保证 `M_AXI_RREADY[p]` 绝不因 D-Plane 下游 MEM 满而反压同口 I-Plane R 响应。
- **端口级独立隔离**：可归属错误（`RRESP/BRESP != OKAY`）精准归属回源平面与子通道，绝不连坐另一平面；不可归属协议错误（非法 `RID/BID`、错 `RLAST`）仅置位故障口的 `port_isolated[p]`，剩余 `M-1` 个健康端口无缝降级接管。

### 4.4 内部引擎协同改造（含 Phase 2 iMEM 双槽契约）

1. **参数化 I-DMA + 并行重组分发 + Phase 2 iMEM 双槽（解决 L1、L2 与换段停顿）**：
   - 实例化 **`NI` 个突发式 `lpu_idma_engine`**（`M=4→2`、`M=6/8→4`），支持 `ARLEN` 最大 32/64 拍与跨端口多在途；东/西半球各自例化 **`REASM_PER_HEM = NI / 2` 条 256-bit 重组与分发管线**（默认 `M=6` 时东 2 路 + 西 2 路，每路每拍 2 字，全芯 48–64 GB/s）。
   - **Phase 2 直接实施 MEM/MXM iMEM 双槽（Ping-Pong，`ENABLE_IMEM_PINGPONG=1`）**：
     - 每个 MEM/MXM 本地 iMEM 拥有两个逻辑槽位 `Slot 0 / Slot 1`（双 Bank 或可配分半地址空间），并维护各自独立的状态机：`FREE → LOADING → SEALED → PRIMED → ACTIVE → DRAINING → FREE`。
     - **后台静默预装**：当 `Active Slot` 正在执行（`program_running_o=1`）时，I-DMA 可直接向状态为 `FREE` 的 `Shadow Slot`（由 `I-Desc.slot_id` 指定）执行 `LOAD_IMEM` / `SEAL_SLOT` / `PRIME_SLOT`，**完全不再受 `endpoint_execution_drained` 阻塞**。
     - **零气泡原子翻页**：当 `Active Slot` 到达段尾且排空完成、同时 `Shadow Slot` 处于 `PRIMED` 且其 `dep_event_mask` 满足时，执行控制层单拍原子切换 `active_slot_q <= !active_slot_q` 启动新段，旧槽位自动转 `FREE` 供下一段预取。
     - **双槽故障隔离**：向 `Shadow Slot` 后台预装时若发生 AXI 读错或格式错，仅将该 `Shadow Slot` 置 `FAULT` 并上报 I-Plane 中断，**正在执行的 `Active Slot` 继续正常跑完不被打断**。
2. **参数化多通道 D-DMA（解决 L3）**：
   - 实例化 **`ND = M` 个独立 Data DMA 通道**（默认 `M=6` 时东 3 路 + 西 3 路），每通道独立 Descriptor FIFO（深度 ≥ 8）、4 KiB 突发拆分器及原生 4 类操作码支持。
3. **参数化流水多波 Native MEM Wave（解决 L4 —— 硬封顶 10 流/半球）**：
   - 废除逐向量 `waiting` 停等与全局单一 `u_transport_native_router`。
   - 东/西半球各自例化 **`W_PER_HEM = min(10, 2 × MD0)` 条并发流水化 Wave 注入器**（`M=4→6`、`M=6→8`、`M=8→10` 流/半球）：
     - 每条 SR 流以 **启动间隔 `II = T` 拍** 背靠背发射，单流稳定吞吐 **`8 B/cycle = 4.0 GB/s`**；
     - `M=4` 全芯 12 流 = **48 GB/s**；默认 `M=6` 全芯 16 流 = **64 GB/s**；`M=8` 硬封顶全芯 20 流 = **80 GB/s 单向**（每半球保底预留 22 条 SR 流给计算核，读写全双工组合可释放至 128 GB/s）；
     - 每条流配备深度 `16 + T` 的 **Wave In-Flight Scoreboard**，按序回收 `mem_ret` 并触发页完成事件，严格保留“末 tile 实写提交”语义。

---

## 5. 问题二详细方案：四平面解耦、双槽控制面与双主线演进

### 5.1 严格正交的 MMIO 控制面与固定 ABI 参数自发现

收口为 **单一 AXI4-Lite 控制面 Slave** + 独立内存常驻 **Descriptor Ring**。寄存器空间按最大档位（`M_MAX = 8`, `ND_MAX = 8`, `NI_MAX = 4`）预留固定偏移，保证 `M = 4 / 6 / 8` 及 `ENABLE_SOC_ARM_CTRL = 0 / 1` **软件驱动 ABI 稳定不变**：

| 地址段 | 所属平面 | 核心寄存器与队列（参数化行为） | 隔离规则 |
|---|---|---|---|
| `0x0000–0x0FFF` | **Global / MIU** | `MIU_CAPABILITY`（只读暴露 `M / MD0 / MI0 / ND / NI / W_PER_HEM / IMEM_SLOTS / ARM_CTRL_MODE`）、`MIU_MODE`、`I_MASK[M-1:0]`、`D_MASK[M-1:0]`、`ROUTING_POLICY`、`WATERMARK_HI/LO`、`PORT_ISOLATED[M-1:0]`、`PORT_PMU[0..7]`（`p ≥ M` 读 0 写忽略） | 仅控制全局路由与监控，不携带业务载荷 |
| `0x1000–0x1FFF` | **I-Plane** | `I_RING[0..NI-1]`（预留 4 槽）、`I_CQ[0..NI-1]`、`IMEM_SLOT_STATE[0..1]`、`ACTIVE_SLOT_ID`、`SLOT_SWAP_CTRL`、`I_FAULT_STATUS[0..1]` | 独立复位/取消/报错；支持双槽独立状态观测 |
| `0x2000–0x2FFF` | **D-Plane** | `D_RING[0..ND-1]`（预留 8 槽，`M=4/6/8` 分别激活 4/6/8 槽）、`D_CQ[0..ND-1]`、`WEIGHT_LEASE_CTRL`、`EXPERT_TBL_BASE/CFG`、`D_FAULT_STATUS` | 统一承接 Direct / Indexed / BG Weight / Expert |
| `0x3000–0x3FFF` | **P-Plane (C2C)** | `P_TX_RING`、`P_RX_RING`、`P_CREDIT_CFG`、`P_LINK_STATUS`、`P_FAULT_STATUS` | 独立于 DDR 与东侧指令分发链 |
| `0x4000–0x4FFF` | **Sync / QCTL** | `EVENT_TABLE`（64–256 个硬件事件槽）、`QCTL_PART_CFG`、`QCTL_EVENT_INJECT`、`IRQ_MASK/STATUS` | **唯一允许跨平面交互的显式同步枢纽** |

### 5.2 统一描述符契约草案（内存对齐，无字段重叠）

所有描述符统一按 **32 B（1 Beat）或 64 B（2 Beats）** 对齐存放在 DDR（或 SoC 本地 TCM），由各平面硬件 Fetcher 自主预取：

1. **Instruction Descriptor（I-Desc，32 B）**：
   - `opcode`（`LOAD_IMEM` / `SEAL_SLOT` / `PRIME_SLOT` / `WAIT_EVENT` / `SIGNAL_EVENT` / `ARM_SLOT_SWAP`）
   - **`slot_id`（Phase 2 正式启用 `0 / 1` 双槽 Ping-Pong）**、`target_hem`、`target_kind`、`queue_id`、`format(96b/128b)`
   - `ddr_src_addr[63:0]`、`byte_count[31:0]`、`imem_base[16:0]`、`expected_words[15:0]`
   - `dep_event_mask`（前置依赖）、`sig_event_id`（装完或封段后发出的显式事件）
2. **Unified Data Descriptor（D-Desc，64 B，统一 4 类数据搬运）**：
   - `opcode`（`DIRECT_LOAD` / `DIRECT_STORE` / `INDEXED_LOAD` / `BG_WEIGHT_LOAD` / `EXPERT_LOAD`）
   - `hem`、`bank`、`stream_id`、`row_start`、`row_stride`、`count`、`ddr_addr[63:0]`、`ddr_stride`
   - **扩展联合体（按 `opcode` 严格互斥解释，无跨端口隐式覆盖）**：
     - `INDEXED_LOAD`：`index_addr[63:0]`、`row_limit[31:0]`
     - `BG_WEIGHT_LOAD`：`generation[63:0]`、`page_id[63:0]`、`win_first`、`win_limit`、`lease_slot`、`bank_mask_id`
     - `EXPERT_LOAD`：`expert_id`、`bank_xor`、`stream_mask`、`lease_slot`、`generation`、`page_id`
   - **显式同步字段**：`dep_event_id`、`sig_event_id` / `qctl_mask_idx`（末 tile 实写或 B 响应完成后触发）。
3. **Peer Descriptor（P-Desc，32 B）**：
   - `opcode`（`PEER_SEND` / `PEER_RECV` / `PEER_BARRIER`）、`remote_node_id`、`hem`、`bank`、`row`、`stream_id`、`count`、`dep_event_id`、`sig_event_id`。

### 5.3 解除全局互锁：以显式 Event 与双槽取代隐式阻塞

| 旧版隐式耦合逻辑（`lpu_transport_control.sv`） | 新版解耦规则 | 直接收益 |
|---|---|---|
| `start_permit` 要求 `!dma_busy_o` | `START / SLOT_SWAP` 仅检查目标 `I-Slot == PRIMED` + 显式声明的 `dep_event_mask` | 无关数据 DMA 在途不再阻塞程序启动 |
| 普通 `data_enable` 要求 `!program_running_o` | D-DMA 按 **Bank/Stream 租约位图** 准入：只要目标 `(hem, bank, stream)` 未被活跃计算占用，运行期同样允许普通 Tensor LOAD/STORE | 解除普通数据搬运在运行期的全盘封锁 |
| `load_permitted` 要求执行排空 + 单槽重装 | **Phase 2 双槽 Ping-Pong**：向空闲 `Shadow Slot` 装载与 `Active Slot` 执行完全并发；重装只清空对应 Slot，不牵连 D-Plane / P-Plane | 消除换段时的指令装载气泡与数据停摆 |
| `program_fault_o` 并入 `desc_failed / bg_abort / dma_isolated_o` | **三平面 + 双槽独立故障域**：单平面或 Shadow Slot 异常仅置位对应故障寄存器并上报中断 | 避免单次数据错或后台预装错拉崩正在运行的计算 |

### 5.4 双主线并行推进策略（`ENABLE_SOC_ARM_CTRL = 0` vs `1`）

遵循“**验证与仿真以无 ARM 独立部署为准，同时为 SoC ARM 集成保留精简编译主线**”的冻结决策，顶层通过 `parameter bit ENABLE_SOC_ARM_CTRL` 控制以下功能划分：

| 模块 / 功能 | **主线 A：`ENABLE_SOC_ARM_CTRL = 0`（默认 · 仿真验证基准）** | **主线 B：`ENABLE_SOC_ARM_CTRL = 1`（SoC ARM 编排精简主线）** |
|---|---|---|
| **顶层控制口与数据面** | 固定 8-Slot AXI4-Lite Slave + `M`×AXI4 MIU + P-Plane | **完全一致（100% 相同接口与描述符 ABI）** |
| **MIU 动态模式切换** | 保留硬件水位自适应状态机 `MODE_AUTO_DYNAMIC` + CSR 覆盖 | 裁剪硬件水位自动升档状态机，由 ARM 固件直接写 `MIU_MODE` / 掩码 |
| **MoE 专家段表 (`u_expert`)** | 例化完整片上 4096×u32 段表、全段预检与驻留缓存命中 | 可选裁剪片上段表（`EXPERT_LOAD` 由 ARM 在 TCM 查表展开为普通 `BG_WEIGHT_LOAD` 批量入 `D-Ring`） |
| **权重页租约与窗口检查** | 保留完整双槽租约、窗口到期检查与 `dma_bg_retire` 握手 | 租约表与消费者计数由 ARM 维护；硬件仅保留轻量安全窗口保护（防止越界写坏活跃 bank） |
| **仿真验证定位** | **主线功能回归、带宽扫参（`M=4/6/8`）与 VCS+Verdi 验收基准** | SoC 协同仿真阶段验证 ARM 固件 + 精简 RTL 端到端闭环 |

---

## 6. 冻结设计指标与 `M = 4 / 6 / 8` 仿真扫参规范

> **基准时钟**：500 MHz（2.0 ns/cycle）。  
> **存储建模口径（冻结）**：**VMODEL 仅以双通道 DDR4-3200（51.2 GB/s = 102.4 B/cycle）作为唯一主签核存储模型**，暂不建模四通道 DDR4 或 3D-DRAM；**CModel 同步支持双通道 DDR4-3200、四通道 DDR4-3200（102.4 GB/s）与更高带宽 3D-DRAM** 用于系统级前瞻评估。  
> **无综合约束（冻结）**：所有指标均通过功能/周期级仿真（规划使用 VCS + Verdi）验收，**本期不开展任何综合与物理面积/Fmax 签核**。

### 6.1 分档位带宽与硬件能力指标（`M = 4 / 6 / 8`）

| 指标项 | 当前基线 (`4fcd327`) | `M = 4` (`3D:1I`) | **`M = 6` (`4D:2I`, 默认)** | `M = 8` (`6D:2I`) |
|---|---:|---:|---:|---:|
| 外部 AXI4 Master 聚合读峰值 (@500 MHz) | 16.0 GB/s (LPU32) / 8.0 GB/s (LPU16) | 64.0 GB/s | **96.0 GB/s** | 128.0 GB/s |
| 稳态默认配额峰值 (`D : I`) | 共享 16 GB/s | 48.0 : 16.0 GB/s | **64.0 : 32.0 GB/s** | 96.0 : 32.0 GB/s |
| 冷装载模式配额峰值 (`D : I`) | 共享 16 GB/s | 16.0 : 48.0 GB/s | **32.0 : 64.0 GB/s** | 32.0 : 96.0 GB/s |
| 内部 D-DMA 通道数 / MEM Wave 单向注入上限 | 1 通道 / ~1.07 GB/s | 4 通道 / 48.0 GB/s（12 流） | **6 通道 / 64.0 GB/s（16 流）** | **8 通道 / 80.0 GB/s（硬封顶 20 流）** |
| 内部 I-DMA 通道数 / 重组分发写入峰值 | 1 通道 / ~0.35 GB/s | 2 通道 / 24–32 GB/s | **4 通道 / 48–64 GB/s** | 4 通道 / 48–64 GB/s |
| **VMODEL 签核目标：双通道 DDR4-3200 (51.2 GB/s) 利用率** | ~2.1%–25% | ≥ 80%（≥ 41.0 GB/s） | **≥ 85%（≥ 43.5 GB/s）** | ≥ 85%（≥ 43.5 GB/s，兼顾读写双工与极低 I 尾延迟） |
| **CModel 前瞻探索：四通道 DDR4 / 3D-DRAM (≥102.4 GB/s) 读吞吐** | ≤ 16.0 GB/s | ≥ 54.0 GB/s | **≥ 64–78 GB/s**（受单向 16 流 64 GB/s 或读写并发释放） | **≥ 76–80 GB/s 单向**（双工可破 100 GB/s） |
| MIU 片上 RX / 重排缓冲规模 | 4 KiB (`RT=128`) | 26 KiB | **39 KiB** | 52 KiB |
| 并发活动 Data 描述符数 | 1（全局串行） | ≥ 4 并发 | **≥ 6 并发** | ≥ 8 并发 |

### 6.2 延迟、隔离与防 HOL 阻塞指标（全档位统一）

| 指标项 | 目标约束 | 验证方法（VCS + Verdi 仿真） |
|---|---|---|
| MIU 端口配额模式切换延迟 | **≤ 2 cycles**（仅更新新请求许可掩码 `[M-1:0]`，无物理口排空） | 满载压测下动态切换 `Steady ↔ Boot`，Verdi 波形核对零长空泡 |
| I-DMA 抢占借用端口最大等待 | **≤ 1 个最大 AXI Burst 发射窗口**（≤ 32 拍） | D 借满 `M` 口时突注 I 请求，测量首 AR 响应时间 |
| 跨平面 HOL 阻塞隔离 | D-Plane 下游 MEM 持续反压 1000 拍时，I-Plane 在保底 `MI0` 端口上吞吐衰减 **0%** | 注入 D 侧反压故障用例，监测 I 侧吞吐与尾延迟 |
| 非 2 幂次与降级负载均衡度 | `K = 3, 5, 6, 7` 活跃口下，各健康口吞吐偏差 **< 5%** | `M=6` 跑满 6 口及注入单口隔离（`K=5`），统计每口 PMU 拍数 |
| iMEM 双槽换段气泡（Phase 2） | 当 `Shadow Slot` 预装完成时间 ≤ 当前段执行时间时，段切换装载气泡 = **0 cycles** | 双段背靠背执行，核对 `Active → Shadow` 翻页拍差 |
| 故障域独立性 | 任一 Plane 或 Shadow Slot 的可归属错 **0 影响**其他 Plane/Active Slot；单口不可归属错仅隔离 `port_isolated[p]` | 注入非法 `RID`/`RRESP` 错误用例，核对健康平面持续完成 |
| BDP 缓冲覆盖率 | 单物理口 RX 缓冲 ≥ **2× 单口 BDP**（`128 beats_D + 64 beats_I`），随 `M` 线性扩容 | 50 拍延迟 + 15 拍抖动 + 乱序返回下满速无气泡 |

### 6.3 必须继承的既有产品正确性契约

新架构不得破坏 `spec_new_c7ae225/C2C_DMA参数化与功能拓展方案.md` 中已验证的核心契约：
1. **完成判据不变**：数据 LOAD 仍以目的 SRAM **末 tile 实写提交**为准；STORE 以所有 AXI **B 响应**回收为准；指令装载以末端 iMEM **实写 commit** 为准。
2. **4 KiB 与对齐不变**：所有 AXI 突发严守不跨 4 KiB 边界；跨步访存自动拆拍或按契约对齐。
3. **错误不回滚与无损隔离不变**：可归属错不回滚已写 SRAM/DDR、绝不发布失败页事件；不可归属错保持粘滞隔离，禁止用超时强行回收 AXI 信用。
4. **原子预检不变**：专家段表（`u_expert`）与后台权重窗口（`u_weight_schedule`）保留全段预检与窗口到期安全排空语义。

### 6.4 产品定型仿真扫参规范（确定最终 `M = 4 / 6 / 8`，纯仿真口径）

在 Phase 1 完成后，基于统一参数化 RTL（`ENABLE_SOC_ARM_CTRL = 0`）+ 双通道 DDR4-3200 模型（VMODEL，VCS+Verdi）与多带宽存储模型（CModel），对 **`M = 4 / 6 / 8`** 执行同源扫参：

| 必测场景 | 重点观测指标（纯仿真，不含综合） | 用于裁决的问题 |
|---|---|---|
| **W1. 冷启动程序装载** | 总装载周期、I-DMA 有效 GB/s、Relay 反压率 | `NI=2` vs `NI=4` 及 `3I / 4I / 6I` 的真实加速拐点 |
| **W2. Decode 权重流（纯读压力）** | 双通道 DDR4-3200 有效利用率、Wave 吞吐、AXI 空闲拍占比 | VMODEL（51.2 GB/s）与 CModel（高带宽）下 `M=4/6/8` 的边际带宽收益 |
| **W3. Prefill + 后台权重 + 换段混合** | I-Plane P99 尾延迟、模式切换空泡、D/I 并发总吞吐 | 验证 `4D:2I` 相比 `3D:1I` 消除双平面竞争的实际收益 |
| **W4. MoE 专家突发 + Indexed KV 混合** | 多描述符隐藏效率、非 2 幂选口均衡度（`K=5/6`） | 验证 `ND=4/6/8` 隐藏索引与专家表开销的收益 |
| **W5. 极端反压 + 单口故障隔离 + 双槽翻页** | 降级后剩余带宽、跨平面 HOL 衰减、Shadow Slot 故障零连坐 | 验证 `M=6/8` 故障容错裕量与双槽并发安全性 |

**纯仿真定型判据**：在双通道 DDR4-3200（VMODEL）主签核基准下结合 CModel 高带宽前瞻数据，若高一档 `M` 相对低一档在关键混合负载（W1–W4）上的有效吞吐或 I-Plane P99 尾延迟改善 **< 5%**，则优先收敛至低一档以控制接口与缓冲复杂度；否则保留默认 **`M = 6`（`4D:2I`）** 或按实测升级至 `M = 8`。

---

## 7. 分阶段实施路线与已冻结决策清单

### 7.1 推荐演进路线（功能与周期仿真驱动，严禁综合）

| 阶段 | 核心交付 | 预期里程碑结果 | 依赖关系 |
|---|---|---|---|
| **Phase 0：仿真工具链切换（前置）** | 按 [VCS_Verdi_WSL本地部署调研报告.md](../VCS/部署文档/VCS_Verdi_WSL本地部署调研报告.md) 在本机 WSL（独立 `F:` 盘发行版）部署 VCS + Verdi，跑通现有 `filelist_program_integrated.f` 与 `shared_dma_system_tb.sv` 的 VCS 编译及 FSDB 波形查看 | 替代本机 XSim 完成大规模功能仿真与多通道波形调试 | 需准备好 Synopsys 安装包与 License 通道 |
| **Phase 1：参数化 MIU + 内部引擎联动 + 扫参定型** | 1. 冻结 `lpu_miu_cfg_pkg.sv`（默认 `M=6`, `MD0=4`, `MI0=2`, `W_PER_HEM=min(10, 2*MD0)`, `ENABLE_SOC_ARM_CTRL=0`）；<br>2. 实现参数化 `lpu_idma_engine[NI]` 与东/西 `REASM_PER_HEM` 并行重组；<br>3. 实现参数化 `lpu_ddma_channel[ND]` 与流水多波 `u_mem_wave[W_PER_HEM]`；<br>4. 实现两级流水 `lpu_miu #(M)`（配额掩码 + 空闲借用 + Credit-Aware/mod-K 选口 + 独立 RX 池）；<br>5. 基于 VCS + 双通道 DDR4-3200 完成 `M = 4 / 6 / 8` 扫参（CModel 同步跑 4ch DDR4 / 3D-DRAM 前瞻） | 指令：0.35 → **32–64 GB/s**<br>数据：1.07 → **43.5+ GB/s**（双通道 DDR4 ≥ 85%）<br>用纯仿真数据锁定最终 `M` | 最小化改动计算核 FU 内部执行逻辑 |
| **Phase 2：四平面解耦 + iMEM 双槽（Ping-Pong）+ 双主线开关** | 1. 收口顶层散乱端口为固定 8-Slot ABI 的 AXI4-Lite CSR + `MIU_CAPABILITY`；<br>2. **直接实施 MEM/MXM iMEM 双槽（Ping-Pong）** 及后台预装/原子翻页；<br>3. 落地独立 `I-Ring[NI]` / `D-Ring[ND]` / `P-Ring` 与统一 64 B Data Descriptor；<br>4. 引入 Event Matrix 解除全局互锁，剥离独立 `P-Plane`；<br>5. 落地 `ENABLE_SOC_ARM_CTRL = 0 / 1` 编译开关并完成主线 A（无 ARM）全量回归 | 彻底消除跨平面 HOL 与换段气泡；建立 ARM/非 ARM 双主线代码框架 | 同步更新 CModel / Runtime 描述符格式 |
| **Phase 3：SoC ARM 协同仿真与大模型负载扩展** | 1. 推进主线 B（`ENABLE_SOC_ARM_CTRL = 1`）对接 SoC ARM 固件仿真；<br>2. 在 VMODEL 逐步打通更完整的大规模推理负载（如 DeepSeek Decoding 子图/整图功能仿真）；<br>3. 仅在顶层完整推理能力达标后，另行立项启动物理综合与板级时序签核 | 完成 SoC 级 ARM 调度闭环与端到端长序列功能验证 | 依赖顶层计算/控制链全量功能就绪（此前严禁综合） |

### 7.2 已冻结架构决策与硬性工程边界（Frozen Decisions）

| 编号 | 决策项 | 已冻结结论 | 在本规范中的落位 |
|---|---|---|---|
| **D1** | 外部存储带宽口径 | **VMODEL 仅以双通道 DDR4-3200（51.2 GB/s）为基准**，不建模 4ch DDR4 / 3D-DRAM；**CModel 同时兼顾 4ch DDR4 及更高带宽 3D-DRAM** | 标题头、§3.2、§6.1、§6.4 |
| **D2** | MIU 端口数与默认配额 | 参数化 `M ∈ {4, 6, 8}`，**默认 `M = 6`、`D:I = 4:2`**，全链路硬件联动，仿真定型最终值 | §1、§3.1–3.2、§4.1–4.3、§6.1 |
| **D3** | 高档位 MEM Wave SR 上限 | 每半球并发流**硬封顶为 10 条流**（`W_PER_HEM = min(10, 2 * MD0)`，`M=8` 单向 20 流 = 80 GB/s） | §1、§4.1、§4.4、§6.1 |
| **D4** | iMEM 双槽（Ping-Pong）时机 | **Phase 2 直接实施** MEM/MXM iMEM 双槽与后台预装 | §1、§4.4、§5.2–5.3、§7.1 |
| **D5** | SoC ARM 控制核路线 | 顶层设可选编译开关 `ENABLE_SOC_ARM_CTRL`，分有/无 ARM 两条主线推进；**验证与仿真基准固定为无 ARM 独立部署（`=0`）** | §1、§3.3、§4.1、§5.4、§7.1 |
| **D6** | 综合红线与仿真工具链 | **本期不做任何规模综合（含子模块综合）**；功能仿真前端计划由 Vivado XSim 切换至 **Synopsys VCS + Verdi（本机 WSL）** | 标题头、§6、§7.1、独立部署调研报告 |
