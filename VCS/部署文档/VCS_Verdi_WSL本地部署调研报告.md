# Synopsys VCS + Verdi 本机 WSL 部署与迁移可行性调研报告

> **版本**：v1.0（2026-12-04 · 本机实测数据 + 工程落地方案）  
> **适用仓库**：`lpu_src/FTLPU-VMODEL`（基线分支 `integration/unified-icu-v1-20261202`，HEAD `4fcd327`）  
> **调研目标**：评估将 `FTLPU-VMODEL` 功能级仿真与调试工具链从本机 Vivado 2023.2 XSim 迁移至 **Synopsys VCS + Verdi（本机 WSL2 部署）** 的硬件条件、磁盘空间、版本选型、Linux 发行版兼容性、GUI 波形显示、License 接入及现有 RTL/TB 迁移成本，给出可直接落地的部署方案。

---

## 1. 结论先行（可行性总评）

**结论：完全可行，但必须避开现有 `C:` 盘 `Ubuntu-22.04`（已有 130 GB 虚拟盘且 glibc 偏新），改在 `F:` 盘（NVMe SSD，192.46 GB 空闲）独立部署 Rocky Linux 8.10（或 AlmaLinux 8.10）WSL2 发行版。**

核心依据（均经本机实测核验）：
1. **算力与内存充足**：本机为 **14 核 20 线程 i7-13700H + 39.73 GB 内存 + Windows 11 23H2（Build 22631）**，双硬盘均为 **NVMe SSD**，满足 VCS 编译链接及 Verdi 波形调试需求。
2. **WSLg 图形通道已就绪**：本机 WSL 3.0.1.0 + WSLg 1.0.79 已原生提供 `DISPLAY=:0` 与 `WAYLAND_DISPLAY=wayland-0`，Verdi GUI 可直接弹出到 Windows 桌面，无需第三方 X Server。
3. **镜像网络已开启（重大利好）**：`C:\Users\huazh\.wslconfig` 已配置 `networkingMode=mirrored`，WSL2 直接共享宿主机网络与物理网卡，**可无缝直连企业/实验室 License 服务器**（如仓库 `scripts/vcs.sh` 默认的 `27000@andromeda`）或使用本机物理 MAC 绑定授权。
4. **核心风险项（磁盘与系统库）**：
   - 现有 `Ubuntu-22.04` 的 `ext4.vhdx` 已占 **`C:` 盘 129.93 GB**，而 `C:` 盘仅剩 **158.24 GB**；若再往里面装 60–100 GB 的 VCS+Verdi 及 FSDB 波形，会直接撑爆 `C:` 盘（Ubuntu 内 `df -h` 显示的 832 GB 空闲只是虚拟上限，极易误判！）。
   - `Ubuntu-22.04` 自带 **GLIBC 2.35**，并非 Synopsys 官方支持目标，容易触发 `GLIBC_PRIVATE` / `libpng12` / `gcc` ABI 兼容问题；改用 **Rocky Linux 8.10（RHEL 8 二进制 100% 兼容，GLIBC 2.28）** 落盘到 **`F:\WSL\EDA_Rocky8`**（Kingston NVMe，**192.46 GB 空闲**）可一步根除磁盘与系统库两大坑。
5. **代码库迁移成本极低**：实扫全仓 472 个 `.sv` 文件，**0 处 Xilinx 专属原语**（`xpm_` / `UNISIM` / `glbl`），且仓库 `scripts/vcs*.sh` 已有 7 个现成 VCS 脚本；唯一需适配的是 `sim/program_load/shared_dma_system_tb.sv` 的 12 个 `DPI-C` 导入函数及 `filelist_program_integrated.f` 的 VCS/FSDB 封装脚本。

---

## 2. 本机软硬件与磁盘实测摸底

以下数据于 2026-12-04 在目标主机实地采集，非估算值：

### 2.1 计算与 WSL2 基础环境

| 检查项 | 本机实测值 | 对 VCS + Verdi 的影响评估 |
|---|---|---|
| 操作系统 | Windows 11 专业版 Build 22631（23H2） | 原生支持 WSLg、镜像网络与稀疏虚拟盘 |
| CPU | Intel Core i7-13700H（**14 核 / 20 线程**） | 支持 VCS 多核并行编译（`-j8`）与多用例回归 |
| 物理内存 | 总计 **39.73 GB**（测时可用 26.04 GB） | **须显式配置 `.wslconfig` `memory=24GB~26GB`**（未配置时默认仅 50% ≈ 19.8 GB） |
| WSL / WSLg 版本 | WSL `3.0.1.0` / Kernel `6.18.40.1` / WSLg `1.0.79` | 完整支持原生 X11（`DISPLAY=:0`）与 Wayland（`wayland-0`） |
| 现有 `.wslconfig` | `networkingMode=mirrored`、`autoProxy=true` | 利好内网 License 直连与物理 MAC 透传；缺少内存/CPU/Swap 上限约束 |
| 现有 WSL 发行版 | `docker-desktop`（默认，WSL2，2.86 GB）<br>`Ubuntu-22.04`（WSL2，GLIBC 2.35，**129.93 GB**） | `Ubuntu-22.04` 体积已过大且位于 `C:` 盘，**强烈不建议复用其安装 EDA** |
| 现有本机仿真器 | Vivado 2023.2 XSim（`Desktop\Vivado2023\...`） | 迁移过渡期可与 WSL VCS 并行对照 |

### 2.2 磁盘拓扑与可用空间评估（关键约束）

| 盘符 | 物理硬盘与总线类型 | 总容量 | 已用 | **当前剩余** | 现有用途 / 承载项 | 是否适合部署 VCS+Verdi |
|---|---|---:|---:|---:|---|---|
| **`C:\`** | Disk 0 · `UMIS RPEYJ1T24MKN2QWY`（NVMe SSD） | 951.64 GB | 793.41 GB | **158.24 GB** | Windows 系统 + 129.93 GB `Ubuntu-22.04` + Vivado | **不推荐**（系统盘安全线需留 ≥ 80 GB，放 80–100 GB EDA 会耗尽安全余量） |
| **`D:\`** | Disk 1 · `KINGSTON SNV3S2000G`（NVMe SSD） | 968.70 GB | 808.73 GB | **159.97 GB** | 已有 `D:\LPU-scratch\`（构建与 XSim 输出缓存） | **次选**（可用，但需与现有 scratch 争抢空间） |
| **`F:\`** | Disk 1 · `KINGSTON SNV3S2000G`（NVMe SSD） | 488.28 GB | 295.82 GB | **192.46 GB** | 通用数据分区，与 `D:` 同盘均为高速 NVMe | **强烈推荐**（剩余空间最大且为 NVMe，独立承载 EDA 虚拟盘最干净） |

### 2.3 磁盘空间占用精确预算

| 组成部分 | 预计占用 | 落盘建议 |
|---|---:|---|
| 安装包暂存（VCS + Verdi + SCL + Installer 压缩包） | 20 – 35 GB | 安装期暂放 `D:\tmp_eda_pkg\`（Windows NTFS 侧），**装完验证通过后立即删除或归档至移动硬盘**，不占 WSL `.vhdx` |
| 解压安装成品（VCS 单版本 + Verdi 同版本 + SCL） | **35 – 60 GB** | 安装在 `F:\WSL\EDA_Rocky8` 内部 `/opt/synopsys`（典型 VCS ~15–25 GB + Verdi ~15–25 GB + SCL/依赖 ~5 GB） |
| 仿真构建缓存（`simv`、`csrc`、`simv.daidir` 按配置复用） | 5 – 15 GB | 放在 WSL 原生 ext4 `/work/sim_cache`（遵循 `AGENTS.md §4.3` 快照复用，杜绝逐用例重复建目录） |
| FSDB 调试波形（按需时间窗抓取） | 10 – 30 GB | 放在 `/work/sim_waves`（单次长仿真全信号 dump 可达数 GB，必须限制抓取模块与时间窗并定期清理） |
| **稳态净占用合计（删安装包后）** | **~55 – 105 GB** | **`F:` 盘 192.46 GB 空闲可留下 ~90–135 GB 安全余量，完全充裕** |

> **关键警告（WSL2 跨盘 I/O 陷阱）**：WSL2 通过 9P 协议访问 `/mnt/c`、`/mnt/d`、`/mnt/f` 时，小文件高频读写速度比原生 ext4 慢 **5–10 倍**。VCS 编译会生成数千个 `.c/.o` 文件（`csrc/`），Verdi dump FSDB 是高吞吐连续写，因此 **VCS 安装目录、编译目录（`-Mdir`）、`simv` 与 `.fsdb` 输出必须全部放在 WSL 内部原生 ext4（物理位于 `F:\WSL\EDA_Rocky8\ext4.vhdx`）**，绝不能直接输出到 `/mnt/c/...`！

---

## 3. 版本选型与 Linux 发行版方案对比

### 3.1 Synopsys VCS + Verdi 版本选型建议

| 版本代次 | 发布周期 | 官方支持 OS | 典型 GCC / ABI | 推荐度与评价 |
|---|---|---|---|---|
| **V-2023.12 / W-2024.09（及以上）** | 2023 底 – 2025 | **RHEL 8 / RHEL 9**（兼容 Rocky/Alma 8–9） | GCC 9.x / C++11 ABI | **首选推荐**：对 SystemVerilog-2017、现代 DPI-C、Verdi FSDB 压缩性能与 WSL2 6.x 内核兼容性最好；与 `FTLPU-CMODEL` 现代 C++ 桥接最平滑 |
| **U-2023.03** | 2023 初 | RHEL 7.9 / RHEL 8 | GCC 9.x | **可用次选**：成熟稳定，在 Rocky Linux 8 上开箱即用 |
| **R-2020.12 / Q-2020.03 及更老版本** | 2020 及以前 | RHEL 7 / CentOS 7 | GCC 6.x–7.x | **不推荐在 Ubuntu 22.04 裸装**：与 GLIBC 2.35 严重冲突，若公司/学校仅提供此老版本，**必须用 Rocky/CentOS 7 Docker 容器**隔离运行 |

**强绑定原则**：**VCS 与 Verdi 必须选用同一大版本（例如同为 `V-2023.12` 或同为 `W-2024.09`）**，或者保证 `Verdi 版本 ≥ VCS 版本`，避免 `libpli` / `novas.tab` / FSDB 格式版本不匹配导致无法 dump 或 Verdi 打开报错。

### 3.2 WSL2 承载环境三方案权衡（给出明确推荐）

| 方案 | 架构方式 | 优点 | 缺点 / 风险 | 结论 |
|---|---|---|---|---|
| **方案 1（推荐）：`F:` 盘新建独立 Rocky Linux 8.10 WSL2** | 下载 Rocky Linux 8.10 官方 rootfs，用 `wsl --import EDA_Rocky8 F:\WSL\EDA_Rocky8 ...` 落盘到 `F:` 盘 | 1. **100% 兼容 Synopsys 官方 RHEL 8 规范**（GLIBC 2.28），几乎零缺库/符号报错；<br>2. 彻底隔离 `C:` 盘与现有 130 GB Ubuntu；<br>3. 独占 `F:` 盘 NVMe 高速 I/O；<br>4. 原生兼容 WSLg 弹窗 Verdi | 需学习少量 `dnf` 代替 `apt` 命令（极简单） | **强烈推荐（主线部署方案）** |
| **方案 2：利用已有 Docker Desktop 跑 Rocky 8 / CentOS 7 容器** | 基于镜像挂载 `F:\EDA_Tools` 与代码目录，在容器内执行 VCS/Verdi | 特别适合**只能拿到 2018–2020 老版本 VCS** 的场景（CentOS 7 容器零污染） | Verdi GUI 透传与交互式终端/VS Code Remote 体验略逊于原生 WSL 发行版 | **老版本 VCS 的最佳备选** |
| **方案 3：直接装进现有 `C:` 盘 `Ubuntu-22.04`** | 复用现有 Ubuntu 22.04 | 省去导入新发行版一步 | 1. **高风险撑爆 `C:` 盘**；<br>2. GLIBC 2.35 + `dash` + 缺失 `libpng12`/旧 Motif 库需手工打补丁，维护成本高 | **不推荐** |

---

## 4. `FTLPU-VMODEL` 从 XSim 迁移至 VCS + Verdi 专项评估

基于对本仓库 472 个 `.sv` 文件及全部脚本的实地扫描：

### 4.1 兼容性现状（好消息多于坏消息）

1. **RTL 纯净度 100%**：全仓 `rtl/`（含 `filelist_product.f` 160 个产品 RTL 文件）与 `sim/` 中 **0 处** Xilinx 专属原语（无 `xpm_*`、无 `UNISIM`、无 `glbl`），**无需任何 IP 替换即可直接进 VCS**。
2. **已有成熟 VCS 基因**：仓库 `scripts/` 已存在 `vcs.sh`、`vcs_mxm_supercell.sh`、`vcs_addsub_max.sh`、`vcs_raw_ops.sh`、`vcs_vxm_*.sh` 共 7 个 VCS 脚本，证明底层计算核（MEM/MXM/SXM/VXM）已通过 VCS 编译验证（统一使用 `-full64 -sverilog -timescale=1ns/1ps -LDFLAGS -Wl,--no-as-needed`）。

### 4.2 必须处理的 4 项迁移适配工作

| 序号 | 迁移点 | 当前实测情况 | VCS + Verdi 适配方案 |
|---|---|---|---|
| **1** | **顶层集成 TB 与文件列表** | `sim/filelist_program_integrated.f` 及 `sim/program_load/*.sv`（含 `shared_dma_system_tb.sv`、`program_system_tb.sv`、`peer_pair_system_tb.sv` 等）目前主要配合 XSim 使用 | 新增 `scripts/vcs_program_sim.sh`：采用 **两步/三步流（`vlogan -sverilog -full64` + `vcs -full64 -kdb -debug_access+...`）**，按顶层参数配置哈希缓存 `simv`，延续仓库 `AGENTS.md §4.3` 的“同配置只展开一次，运行期通过 `+mode=` / `+plusargs` 批量复用 `simv`”原则 |
| **2** | **`shared_dma_system_tb.sv` 的 DPI-C 桥接** | 该 TB 第 1156–1167 行包含 **12 个 `import "DPI-C"`**（`ip_can_bind` 等） | 在 VCS 中直接将对应 `.cpp` 源码或编译好的 `.so` 传入 `vcs`（`-CFLAGS "-std=c++17"` 或运行时 `-sv_lib <path>`）；确保 C++ 编译器与 VCS 期望的 GCC ABI 一致（Rocky 8 下使用 `gcc-toolset-9/10` 或检查 `vcs -help` 默认 GCC） |
| **3** | **Verdi FSDB 按需波形控制** | 现有 TB 无 `$fsdbDumpfile` 钩子 | 在 TB 顶层添加条件宏（`` `ifdef DUMP_FSDB ``）与 plusarg（`+fsdb_file=... +fsdb_start=... +fsdb_stop=...`）：普通回归**关闭 `-debug_access+all`** 以获得最高仿真速度（比开全调试快 2–5×）；定位首错时再编译 debug 快照并按模块/时间窗抓 FSDB |
| **4** | **资源并发与内存控制（对齐 `AGENTS.md §4.2`）** | 仓库强制全机最多 4 个仿真作业、CPU ≤ 75%、内存 ≤ 80% | VCS 编译期限制 `-j4`（单作业），全机调度锁同时纳管 WSL 内 `vcs`/`simv` 进程；`.wslconfig` 限制 `memory=24GB` 防止单次大波形拖垮宿主机 |

### 4.3 XSim vs VCS + Verdi 预期收益对照

| 维度 | 当前 Vivado 2023.2 XSim（Windows） | 目标 Synopsys VCS + Verdi（WSL2 Rocky 8） |
|---|---|---|
| 大规模全顶层编译/展开速度 | 慢（且 `xelab` 内存峰值高、重复展开耗时） | 支持 `vlogan` 增量编译 + KDB 并行构建，增量修改仅重编改动模块 |
| 长周期功能仿真速度（如多页权重/MIU 扫参） | 较慢（单核解释/半编译） | 编译为本地 x86-64 原生二进制 `simv`，通常快 **3× – 10×** |
| 多通道并发波形调试（6×AXI + 16 流 Wave） | Vivado GUI 波形大文件卡顿、无信号追踪/nTrace | **Verdi nWave + nTrace + Active Annotation**：源码-波形双向联动追踪驱动源，FSDB 体积远小于 WDB/VCD，极适合排查跨平面 HOL 阻塞与协议握手指纹 |
| 协议断言与覆盖率（SVA / Functional Coverage） | 支持有限 | 完整支持 SVA 断言、AXI4 协议检查与覆盖率收集，完美匹配新 MIU 架构验证 |

---

## 5. 推荐落地部署步骤（Checklist）

> 说明：以下为正规软件安装与环境配置清单。请确保从合法渠道（公司/学校 SolvNetPlus 或内部软件库）获取 Synopsys 安装包及授权。

### Step 1：配置 Windows 侧 `.wslconfig`（释放内存并启用稀疏磁盘）
编辑 `C:\Users\huazh\.wslconfig`，保留现有 `mirrored` 网络并补齐资源配额（修改后执行 `wsl --shutdown` 生效）：
```ini
[wsl2]
networkingMode=mirrored
autoProxy=true
memory=24GB
processors=12
swap=8GB
autoMemoryReclaim=gradual
sparseVhd=true
```
*(说明：39.73 GB 物理内存下给 WSL 上限 24 GB，既保证 VCS/Verdi 充裕内存，又给 Windows 留出 ~15 GB，防止整机内存突破 80% 警戒线；`sparseVhd=true` 允许删除临时仿真文件后自动回收 `F:` 盘空间。)*

### Step 2：在 `F:` 盘创建独立 Rocky Linux 8.10 WSL2 发行版
1. 获取 Rocky Linux 8.10 最小容器/rootfs 压缩包（`Rocky-8-Container-Base.latest.x86_64.tar.xz`）；
2. 在 PowerShell 中导入至 `F:\WSL\EDA_Rocky8`：
   ```powershell
   mkdir F:\WSL\EDA_Rocky8
   wsl --import EDA_Rocky8 F:\WSL\EDA_Rocky8 <path_to_rocky8_rootfs.tar.xz> --version 2
   ```
3. 核对验证：
   ```powershell
   wsl -d EDA_Rocky8 -- cat /etc/redhat-release
   wsl -d EDA_Rocky8 -- ldd --version | head -n 1   # 应为 glibc 2.28
   wsl -d EDA_Rocky8 -- printenv DISPLAY WAYLAND_DISPLAY
   ```

### Step 3：安装 Rocky 8 依赖库与基础编译链
进入 `EDA_Rocky8` 后安装 Synopsys VCS/Verdi 运行与 GUI 所需系统包：
```bash
dnf install -y tcsh ksh bash git make cmake gcc gcc-c++ gdb which tar bzip2 xz \
  libX11 libXext libXrender libXtst libXi libXft libXScrnSaver libXt libXp \
  libpng12 ncurses-compat-libs motif elfutils-libelf numactl-libs redhat-lsb-core \
  mesa-libGL mesa-libGLU fontconfig dejavu-sans-fonts
```
*(注：若 VCS 版本需要 GCC 9.x，一并安装 `gcc-toolset-9` 或 `gcc-toolset-11` 并按版本手册设置 `VCS_CC` / `PATH`。)*

### Step 4：安装 VCS + Verdi 至 `/opt/synopsys`
1. 将安装包暂存到 Windows `D:\tmp_eda_pkg\`（在 WSL 中以 `/mnt/d/tmp_eda_pkg` 只读挂载）；
2. 在 WSL 内新建 `/opt/synopsys` 与 `/work`（均位于 `F:` 盘高速 ext4 内）；
3. 通过 Synopsys Installer（CLI 模式 `./setup.sh -install_as_root` 或 WSLg GUI）将 **VCS** 与 **Verdi** 安装到 `/opt/synopsys/vcs/<ver>` 与 `/opt/synopsys/verdi/<ver>`；
4. 安装完成并通过冒烟测试后，清理 `D:\tmp_eda_pkg\` 释放空间。

### Step 5：配置环境变量与 License 连通性验证
在 `~/.bashrc` 中配置：
```bash
export SYNOPSYS_ROOT=/opt/synopsys
export VCS_HOME=$SYNOPSYS_ROOT/vcs/<VERSION>
export VERDI_HOME=$SYNOPSYS_ROOT/verdi/<VERSION>
export NOVAS_HOME=$VERDI_HOME
export PATH=$VCS_HOME/bin:$VERDI_HOME/bin:$PATH
export LD_LIBRARY_PATH=$VERDI_HOME/share/PLI/VCS/LINUX64:${LD_LIBRARY_PATH:-}

# 优先对接企业/实验室现网浮动 License 服务器（mirrored 网络下直通）
export LM_LICENSE_FILE=27000@<license_server_host>
# 可选：若内网服务器为仓库 scripts/vcs.sh 中的默认主机：27000@andromeda
```
验证清单：
1. **License 连通性**：`lmstat -a -c $LM_LICENSE_FILE`（确认可拿到 `VCSCompiler_Net` / `VCSRuntime_Net` / `Verdi` 席位）；
2. **VCS 冒烟**：编译一个最小 SV 文件测试 `vcs -full64 -sverilog` 与 `./simv`；
3. **Verdi WSLg GUI 冒烟**：直接执行 `verdi &`，确认 Windows 桌面正常弹出主界面、字体清晰、可加载测试 `.fsdb` 波形（若 Wayland 下菜单偶发缩放异常，可显式加 `export GDK_BACKEND=x11` 走 WSLg XWayland 渲染）；
4. **项目回归冒烟**：将 `FTLPU-VMODEL` 源码映射/克隆或通过只读路径引至 `/work/vmodel_run`，先跑通 `scripts/vcs_mxm_supercell.sh` 单例，再接入 `filelist_program_integrated.f` 全顶层仿真。

---

## 6. 潜在风险与待确认前置事项

在正式动工安装前，需先确认以下 3 项外部前置条件：

1. **License 来源确认**：请确认本地 WSL 是直接连学校/公司内网浮动服务器（如 `scripts/vcs.sh` 里的 `27000@andromeda`），还是采用独立的官方单机授权？若是内网服务器，可在当前 `Ubuntu-22.04` 中先测一次端口连通性（`nc -zv <host> 27000`），确认网络策略放行后再部署。
2. **可用安装包版本确认**：请确认手头可获取的 VCS + Verdi 具体发行版本（推荐 `V-2023.12` / `W-2024.09` 及以上，搭配方案 1 Rocky 8；若仅有 `2018/2020` 老版本，则直接切方案 2 CentOS 7 容器，避免在 Rocky 8/Ubuntu 22 上浪费排错时间）。
3. **跨盘源码工作流约定**：产品源码仍固定位于 `C:\Users\huazh\Desktop\LPU\lpu_src\FTLPU-VMODEL`（遵守仓库 `AGENTS.md §4.4`），WSL 内 VCS 脚本通过 `/mnt/c/Users/huazh/Desktop/LPU/lpu_src/FTLPU-VMODEL` **只读读取源码**，同时将所有编译目录（`-Mdir`）、`simv`、日志和 `.fsdb` 波形重定向至 **WSL 内部 `/work/lpu_sim/`（物理落盘 `F:` NVMe）**，兼顾“单一产品源码真源”与“满速 NVMe 编译/波形性能”。
