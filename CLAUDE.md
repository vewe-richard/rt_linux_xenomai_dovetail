# Xenomai Dovetail on Qualcomm RB3 Gen2 — Project Guide

## Environment Detection

Claude Code 可能运行在两台机器上，根据 `$(whoami)@$(hostname)` 判断：

| 机器 | user@hostname | 角色 | 能直接访问板子？ |
|------|--------------|------|:---:|
| **Laptop** | `richard@` (your dev laptop) | 代码开发、git 操作、Yocto 构建 | 否（需 SSH 到 RB3 server）|
| **RB3 server** | `rb3@rb3dev` | 板子交互（ADB、烧录、内核替换、继电器控制）| **是**（USB 直连 + WiFi 继电器）|

**Claude 的工作原则**：
- 运行命令前，先确认当前在哪台机器上（`whoami && hostname`）
- 操作板子（ADB、继电器、串口）→ 确认在 **RB3 server** 上执行
- 代码编辑、git 操作 → 两边都可以，但通常在本机做；RB3 server 上可通过 `git pull` 同步
- **路径始终以 `CLAUDE.md` 所在目录为项目根目录**，所有相对路径（`linux-dovetail/`、`qcom/` 等）都是相对于此目录

## Two-Machine Workflow

```
┌─────────────────────┐         SSH (5522)        ┌──────────────────────┐
│  Laptop              │ ──────────────────────→  │  RB3 server (rb3dev) │
│  ~/work/2026/xenomai │ ←──────────────────────  │  /home/rb3/work/     │
│                       │     git pull / rsync     │    2026/xenomai/     │
│                       │                          │                      │
│  Role:                │                          │  Role:               │
│  • Code editing       │                          │  • ADB shell         │
│  • Git commits        │                          │  • Kernel replace    │
│  • Yocto builds (?)   │                          │  • QDL flash         │
│  • QEMU testing       │                          │  • Relay control     │
└─────────────────────┘                          └──────────────────────┘
                                                          │ USB + WiFi
                                                          ▼
                                                   ┌────────────────┐
                                                   │  RB3 Gen2      │
                                                   │  Vision Kit    │
                                                   └────────────────┘
```

**同步方式**：Laptop 上编辑代码 → `git commit` + `git push` → RB3 server 上 `git pull`

**RB3 server 登录**：
```bash
ssh rb3@45.80.139.198 -p 5522   # 密码: rb3
sudo 密码: rb3
```

## Network / Proxy

**Laptop 需要代理，RB3 server 不需要。**

在 **Laptop** 上运行需要外网的命令（git clone、pip install、bitbake 等）前：
```bash
export http_proxy="http://127.0.0.1:12334"
export https_proxy="http://127.0.0.1:12334"
export HTTP_PROXY="http://127.0.0.1:12334"
export HTTPS_PROXY="http://127.0.0.1:12334"
```
`~/start-claude-with-proxy.sh` 中已配好。

在 **RB3 server** 上通常不需要代理，直接访问外网。

## Project Context
- **Client**: Meyer Elektronik & IT (Switzerland), contact Jonathan
- **Project**: Port Xenomai 3.3.x with Dovetail onto Qualcomm RB3 Gen2 Vision Kit
- **Deliverable**: Yocto layer (meta-qcom-xenomai) with bitbake recipes, kernel patches, and configs
- **Reference**: `meta-qcom-realtime` (uses PREEMPT_RT, same pattern but we use Xenomai/Dovetail instead)

## Collaboration Preferences
- Richard prefers reading Chinese, but may write questions in English
- Claude should reply in Chinese by default; switch to English if Richard uses English
- 回答用中文，代码和命令保持英文
- Richard 学习 Xenomai / Dovetail 概念时：快速直接回答，不要去搜代码、搜文件、或者做跟问题无关的重型操作

## Board Access & Control (RB3 server only)

> ⚠️ **2026-12-11**: RB3 server（`45.80.139.198:5522`）当前不可达，继电器也不可用。
> 硬件到货后改用笔记本 USB 直连：`./boardctl-local.sh`，详见
> [notes/boardcontrol/local-board-runbook.md](notes/boardcontrol/local-board-runbook.md)。

所有板子操作命令都在 **RB3 server** 上执行。Laptop 上需要先 SSH 到 rb3dev。

详细文档：`notes/boardcontrol/REMOTE-ACCESS.md`

### WiFi 继电器控制（电源、模式切换）

RB3 板子和 USB Hub 通过 WiFi 继电器远程控制电源：

| 继电器 | IP 地址 | Channel | 用途 |
|--------|---------|---------|------|
| **Power** | `10.0.198.19` | 1 | RB3 板子电源开关 |
| **F_DL** | `10.0.198.20` | 0 | 强制下载 (QDL) 模式按钮 |
| **USB Hub** | `10.0.198.21` | 0 | USB Hub 电源（所有 USB 设备）|

```bash
# 查询状态
curl "http://10.0.198.19/relay/1"   # Power relay
curl "http://10.0.198.20/relay/0"   # F_DL relay
curl "http://10.0.198.21/relay/0"   # USB Hub relay

# 控制命令
curl "http://10.0.198.19/relay/1?turn=on"    # 板子上电
curl "http://10.0.198.19/relay/1?turn=off"   # 板子断电
curl "http://10.0.198.20/relay/0?turn=on"    # F_DL 按下（QDL 模式用）
curl "http://10.0.198.20/relay/0?turn=off"   # F_DL 松开
curl "http://10.0.198.21/relay/0?turn=on"    # USB Hub 上电
curl "http://10.0.198.21/relay/0?turn=off"   # USB Hub 断电（恢复卡住的 USB）
```

USB Hub 继电器独立于板子电源，可以在不整板断电的情况下恢复卡住的 USB 设备。

### ADB 访问

板子 USB gadget 为 `05c6:9135`，三个接口（DIAG + QMI + ADB），**无 CDC ACM 串口**，ADB 是主要交互方式。

```bash
# 验证 ADB 连接
adb devices                     # 应显示: 5e90b593   device
adb shell                       # 进入板子 shell

# 如 ADB 卡住（不显示 device），重置 USB：
echo 0 | sudo tee /sys/bus/usb/devices/5-1/authorized
sleep 2
echo 1 | sudo tee /sys/bus/usb/devices/5-1/authorized
adb kill-server
sudo adb start-server
adb devices
```

### 串口 Console

板子 UART 通过 **Prolific PL2303GD** USB 串口适配器连接（USB ID: `067b:23a3`，VIA Labs USB Hub 下游）。
UART 路径：`/dev/ttyACM0`，**115200 8N1**。QDL 模式 (9008) 时串口无输出。

**注意**：`/dev/ttyACM0` 默认权限需要 `sudo`（或把用户加入 `dialout` 组）。

```bash
sudo stty -F /dev/ttyACM0 115200
sudo cat /dev/ttyACM0 | tr "\r" "\n"
```

**推荐**：用 `./boardctl.sh console` 或 `./boardctl.sh serial-boot` 自动处理权限。

### 板子 USB 模式

| PID | 模式 | 说明 |
|-----|------|------|
| `05c6:9135` | Normal | 正常启动，可用 `adb shell` |
| `05c6:9008` | QDL/EDL (Sahara) | 强制下载模式，需 `qdl` 工具烧录 |
| `05c6:900e` | QDLOAD (Firehose) | Firehose programmer 加载后 |

### 内核替换（不重新烧录完整镜像）

板子使用 UKI (Unified Kernel Image)，内核在 ESP (`/dev/sda7`, FAT32) 的 `/EFI/Linux/uki.efi`。

```bash
# 挂载 ESP 替换内核
adb shell "mount /dev/sda7 /mnt"
adb push Image /mnt/EFI/Linux/uki.efi
adb shell "umount /mnt"

# 替换内核模块
adb push kernel-modules.tgz /var/volatile/
adb shell "tar xzf /var/volatile/kernel-modules.tgz -C /lib/modules/"
```

重要：替换 `/boot/Image` 无效果，UEFI 不使用 rootfs 中的 `/boot/` 目录。

### 当前板子状态（2026-05-19 QLI 1.8 烧录成功）

| 项目 | 值 |
|------|------|
| Kit 型号 | RB3 Gen2 **Vision Kit**（带 Vision Mezzanine + 双摄像头）|
| SDK | **QIMP** (Qualcomm Intelligent Multimedia Product) |
| QLI 版本 | **1.8** (Ver.1.1, qim-product-sdk 2.3.1) |
| SoC | QCS6490 (Chip Ver 1.0, JTAG ID 0x001980e1) |
| RAM | **6 GB** (Rank 0: 2048MB + Rank 1: 4096MB, LP4 DDR @ 1555 MHz) |
| UFS | SAMSUNG KM2L9001CM-B518 (Gear 4, LUN 1 boot) |
| PMIC | A:2.0 B:1.0 C:2.2 I:1.0 (PM8 0x4) |
| Serial Number | **0x5E90B593** |
| Host 工具链 | GCC 13.4.0, Binutils 2.42.0 |
| Hypervisor | Gunyah (cold boot) |
| XBL | `BOOT.MXF.1.0.c1-00475-KODIAKLA-1` (2026-03-06) |
| UEFI | `6.0.260306.BOOT.MXF.1.0.c1-00475-KODIAKLA-1` (2026-03-06) |
| **当前内核** | **`6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty`** (2026-03-18, PREEMPT, aarch64) |
| Kernel cmdline | `root=/dev/disk/by-partlabel/system rw rootwait console=ttyMSM0,115200n8 earlycon ...` |
| DISTRO | `qcom-wayland` (OSTree-based UKI boot) |
| MACHINE (Yocto) | `qcs6490-rb3gen2-vision-kit` |
| USB ID | `05c6:9135` (Normal), `05c6:9008` (QDL/EDL) |
| ADB | `5e90b593 device` — **正常** |
| ESP partition | `sda7` (512MB FAT32) |
| UKI path | OSTree: `ostree/poky-<hash>/vmlinuz-6.6.119-...` |
| 串口 adapter | **Prolific PL2303GD** (USB `067b:23a3` → `/dev/ttyACM0` @ 115200 8N1) |
| Boot chain | PBL → SBL1 → Gunyah Hypervisor → UEFI → systemd-boot → Linux — **全链路 OK** |
| 状态 | **正常运行，kernel 6.6.119 就位，可开始 Dovetail 补丁** |

> **重要**: 6.6.119 正是打 Dovetail 补丁的目标内核版本。QLI 1.4 Core/Vision Kit XBL 不兼容 (Error 65)，
> QLI 1.8 Vision Kit XBL 修复了该问题。详细烧录经验见 `notes/boardcontrol/flash-qli1.4.md`。

### 板子管理脚本

`boardctl.sh` 提供交互式环境管理，详见 `./boardctl.sh help`。

```bash
./boardctl.sh status        # 全貌：继电器、USB、ADB、串口
./boardctl.sh power on/off/cycle  # 电源控制
./boardctl.sh usb reset     # USB Hub 重置
./boardctl.sh serial-boot   # Power cycle + 抓取串口 boot log
./boardctl.sh console       # 实时串口 console
./boardctl.sh enter-qdl     # 自动进入 QDL 模式
./boardctl.sh push-kernel <Image> [modules.tgz]  # 推送新内核
```

## OCR Screenshot Tool — 图片文字提取

DeepSeek 不支持多模态，需要读取图片中文字时按以下流程：

### 首次自动安装
1. 检查工具是否已安装：
   `test -x ~/deepseek-with-claude-code-skills/venv/bin/python && test -f ~/deepseek-with-claude-code-skills/ocr-slice.py`
2. 若未安装，询问用户是否自动安装（需代理），确认后执行：
   ```
   git clone https://github.com/vewe-richard/deepseek-with-claude-code-skills.git ~/deepseek-with-claude-code-skills
   python3 -m venv ~/deepseek-with-claude-code-skills/venv
   ~/deepseek-with-claude-code-skills/venv/bin/pip install easyocr numpy pillow
   ~/deepseek-with-claude-code-skills/venv/bin/python -c "import easyocr; easyocr.Reader(['ch_sim','en'], gpu=False)"
   ```
3. 安装完成后验证：
   `~/deepseek-with-claude-code-skills/venv/bin/python ~/deepseek-with-claude-code-skills/ocr-slice.py --quiet ~/deepseek-with-claude-code-skills/verify.jpg`
   确认输出包含 `[verify-ok]`

### 日常使用
当用户让你读截图/图片时，直接跑：
```
~/deepseek-with-claude-code-skills/venv/bin/python ~/deepseek-with-claude-code-skills/ocr-slice.py --quiet <图片路径>
```
拿到文字后分析内容。

## Key Repos (local clones)

所有路径相对于项目根目录（`CLAUDE.md` 所在目录）：

| Repo | Directory | Version | Role |
|------|-----------|---------|------|
| linux-dovetail | `linux-dovetail/` | **v6.6.69** + Dovetail patches | Upstream Dovetail kernel (patch source) |
| Qualcomm downstream | `qcom/` | **6.6.119** QCLINUX 1.0 | Target kernel base (Qualcomm BSP) |
| Xenomai 3.3.x | `xenomai/` | stable/v3.3.x | Xenomai userspace + kernel cobalt driver |
| meta-qcom-realtime | `meta-qcom-realtime/` | QCLINUX 1.8 reference | Yocto layer template (PREEMPT_RT, not Xenomai) |

## Version Mismatch — the core problem

```
dovetail:  v6.6.69  (mainline base + dovetail patches)
qcom:      v6.6.119 (mainline base + Qualcomm BSP patches)
target:    6.6.119 + dovetail + Qualcomm BSP
```

**Strategy**: Take QCOM 6.6.119 as base, extract and apply Dovetail patches on top.
Why: Qualcomm BSP patches (thousands) are vendor-specific and fragile. Dovetail patches are
a smaller, well-structured series that touches generic kernel infrastructure (irq pipeline).

## Task Breakdown

### Phase 1: Extract Dovetail Patches from linux-dovetail

**Common ancestor (baseline)**: `a30cd70ab75a` — Linux 6.6.69 (verified identical in both trees)

```bash
cd linux-dovetail
# Step 1: Verify commit range — should be ~179 dovetail commits
git log --oneline a30cd70ab75a..HEAD | wc -l
git log --oneline a30cd70ab75a..HEAD | head -20   # spot-check: all dovetail?

# Step 2: Generate patch series
mkdir -p ../patches-dovetail
git format-patch -o ../patches-dovetail/ a30cd70ab75a..HEAD
# → produces 0179-*.patch files
```

**Result (2026-05-08)**: 179 patches generated in `patches-dovetail/`.

### Phase 2: Apply Dovetail to QCOM 6.6.119
```bash
cd qcom
# Apply dovetail patches one by one, fix conflicts
for p in ../patches-dovetail/*.patch; do
  git am --3way "$p" || break  # stop at conflict, resolve manually
done
```

Key conflict areas to expect:
- `kernel/irq/` — interrupt handling, both trees heavily modified
- `arch/arm64/Kconfig` — vendor additions vs dovetail select
- `kernel/sched/` — scheduling changes
- `include/linux/` — irq and signal headers
- Qualcomm's power management (msm-pm) and remote proc may conflict

### Phase 3: Configure and Build
- Set `CONFIG_DOVETAIL=y` (enables interrupt pipeline)
- Set `CONFIG_XENOMAI=y` (enables cobalt core)
- Set `CONFIG_PREEMPT=y` (Dovetail works best with voluntary preempt off, full preempt on)
- Qualcomm-specific RT fixes from the reference layer:
  - Disable `BCL` driver (battery current limiting conflicts with RT)
  - Disable `MSM_DISPLAY` or patch to compile with RT

### Phase 4: Xenomai Userspace Recipe
- `scripts/prepare-kernel.sh` prepares the kernel tree (copies cobalt driver, sets up Kconfig)
- Yocto recipe calls prepare-kernel after applying dovetail patches
- Then compiles kernel + xenomai userspace together

### Phase 5: Yocto Layer Structure (model after meta-qcom-realtime)
```
meta-qcom-xenomai/
├── conf/
│   └── layer.conf
├── recipes-kernel/
│   └── linux/
│       ├── linux-qcom-xenomai_6.6.bb       # main recipe
│       ├── linux-qcom-xenomai/
│       │   ├── dovetail-patches/           # extracted dovetail patches for 6.6.119
│       │   │   └── *.patch
│       │   ├── qcom_rt_fixes/              # Qualcomm-specific RT fix patches
│       │   │   └── *.patch
│       │   ├── xenomai.cfg                 # CONFIG_DOVETAIL=y, CONFIG_XENOMAI=y, etc.
│       │   └── dovetail-patch.inc          # SRC_URI for dovetail patches
│       └── xenomai/
│           └── xenomai_3.3.bb              # Xenomai userspace recipe
├── recipes-extended/
│   └── ...                                  # procps, irqbalance bbappends
├── recipes-core/
│   └── ...                                  # init scripts tweaks
└── README.md
```

## Reference: meta-qcom-realtime layer structure

The reference uses `linux-qcom-base_6.6.bb` as the base (from qcom-manifest),
adds `patch-6.6.119-rt67.patch.gz` via `SRC_URI`, and applies RT config fragments.

Key files we studied:
- `recipes-kernel/linux/linux-qcom-base-rt_6.6.bb` — requires base recipe, adds RT
- `recipes-kernel/linux/linux-qcom-base-rt/rt-patch.inc` — patch URL
- `recipes-kernel/linux/linux-qcom-base-rt/configs/qcom_rt.cfg` — CONFIG_PREEMPT_RT=y
- `recipes-kernel/linux/linux-qcom-custom-rt/` — additional QCOM-specific RT fixes

## Relevant Links (from client)

| Resource | URL |
|----------|-----|
| Xenomai dovetail kernel | https://gitlab.com/Xenomai/linux-dovetail/-/tree/v6.6.y-dovetail |
| Xenomai stable/3.3.x | https://gitlab.com/Xenomai/xenomai3/xenomai/-/tree/stable/v3.3.x |
| QCOM downstream kernel | https://git.codelinaro.org/clo/la/kernel/qcom/-/tree/kernel.qclinux.1.0.r1-rel |
| QCOM manifest (quic-yocto) | https://github.com/quic-yocto/qcom-manifest/tree/qcom-linux-scarthgap |
| QCOM manifest mirror | https://github.com/qualcomm-linux/qcom-manifest/blob/qcom-linux-scarthgap/README.md |
| QCOM Linux build guide (doc 80-70029-254) | https://docs.qualcomm.com/doc/80-70029-254/topic/github_workflow_unregistered_users.html |
| meta-qcom-realtime | https://github.com/qualcomm-linux/meta-qcom-realtime |

## QCOM QLI 1.8 Build Context

### 官方 manifest 仓库 (quic-yocto)

Qualcomm 使用两个 GitHub org：
- `https://github.com/quic-yocto/qcom-manifest` — Qualcomm Innovation Center 主仓库
- `https://github.com/qualcomm-linux/qcom-manifest` — 公开镜像

QLI 1.8 内核版本为 **6.6.119**，已验证的 manifest 如下（来源 GitHub API）：

| Manifest | 说明 |
|----------|------|
| `qcom-6.6.119-QLI.1.8-Ver.1.0.xml` | 基础版本 |
| `qcom-6.6.119-QLI.1.8-Ver.1.1.xml` | **最新版本** |
| `qcom-6.6.119-QLI.1.8-Ver.1.1_realtime-linux-1.1.xml` | 含实时 Linux (PREEMPT_RT) |
| `qcom-6.6.119-QLI.1.8-Ver.1.1_qim-product-sdk-2.3.1.xml` | 含多媒体 SDK |
| `qcom-6.6.119-QLI.1.8-Ver.1.1_robotics-sdk-1.1.xml` | 含机器人 SDK |

### 标准构建流程 (Docker 方式)

参考文档 80-70029-254 和 Critical Link 验证的流程：

```bash
# === 步骤 1: 初始化 repo ===
repo init -u https://github.com/quic-yocto/qcom-manifest \
          -b qcom-linux-scarthgap \
          -m qcom-6.6.119-QLI.1.8-Ver.1.1.xml
repo sync

# === 步骤 2: 拉取 Docker 镜像 (Ubuntu 22.04 Yocto 环境) ===
docker pull crops/poky:ubuntu-22.04

# === 步骤 3: 启动 Docker 容器并构建 ===
docker run --rm -it -e LOCAL_USER_ID=`id -u $USER` \
           -v `pwd`:/work crops/poky:ubuntu-22.04 \
           --workdir=/work /bin/bash

# 在容器内：
export EXTRALAYERS="meta-qcom-realtime"  # 如需 RT 支持 (我们参考用)
MACHINE=qcs6490-rb3gen2-vision-kit \
  DISTRO=qcom-wayland \
  QCOM_SELECTED_BSP=custom \
  source setup-environment

bitbake qcom-multimedia-image
```

### 关键变量说明

| 变量 | 值 | 说明 |
|------|-----|------|
| `MACHINE` | `qcs6490-rb3gen2-vision-kit` | RB3 Gen2 Vision Kit, QCS6490 SoC, ARM64 |
| `DISTRO` | `qcom-wayland` | QCOM Wayland 发行版 |
| `QCOM_SELECTED_BSP` | `custom` | 使用 custom BSP (含多媒体/GPU)，默认即为此值 |
| `EXTRALAYERS` | 空格分隔的 layer 列表 | 构建前声明额外 Yocto 层 |

### 不使用 Docker 的替代方式

`setup-environment` 脚本位于 `layers/meta-qcom-hwe/scripts/`，也可以直接在宿主机运行：
```bash
MACHINE=qcs6490-rb3gen2-vision-kit DISTRO=qcom-wayland source setup-environment
bitbake qcom-multimedia-image
```
需提前安装 Yocto 所需的宿主机依赖包 (`gawk wget git diffstat unzip texinfo gcc build-essential chrpath socat cpio python3 ...`)。
**注意**：RB3 server 磁盘空间有限（~120GB 需要），Yocto 构建应在 Laptop 上进行。

### 硬件需求

- 磁盘空间：~120 GB
- 构建时间：2-10 小时（取决于机器性能）
- 验证过的宿主机 OS：Ubuntu 24.04 / 22.04

## Dovetail vs PREEMPT_RT — Key Differences

| | PREEMPT_RT | Dovetail + Xenomai |
|--|-----------|--------------------|
| Approach | Make Linux itself real-time | Interrupt pipeline + co-kernel |
| Latency | ~20-50 µs | ~5-20 µs (better) |
| User API | Standard POSIX + RT threads | Xenomai skins (Alchemy, POSIX, VxWorks) |
| Kernel drivers | Normal Linux drivers need RT conversion | Dedicated RTDM (Real-Time Driver Model) |
| Complexity | Patches the kernel directly | Interrupt stage between hardware and Linux |

## Work Directory Layout

项目根目录 = `CLAUDE.md` 所在目录。两端目录路径不同但结构一致：

```
$PROJECT_ROOT/
├── CLAUDE.md              ← this file
├── STEP-BY-STEP.md        ← 详细操作手册
├── linux-dovetail/         ← ❌ 已删除（可 clone，见 notes/recovery-inventory.md）
├── qcom/                   ← ❌ 已删除（可 clone，见 notes/recovery-inventory.md）
├── xenomai/                ← ❌ 已删除（可 clone，见 notes/recovery-inventory.md）
├── meta-qcom-realtime/     ← reference Yocto layer
├── patches-dovetail/       ← extracted dovetail patches
├── notes/                  ← 笔记和文档
│   └── boardcontrol/       ← 板子控制相关文档
├── build/                  ← [future] yocto build output (Laptop only)
└── meta-qcom-xenomai/      ← ✅ 已交付 Yocto layer (v0.3, cloned from GitHub)
```

| 机器 | PROJECT_ROOT |
|------|-------------|
| Laptop | `/home/richard/work/2026/xenomai/` |
| RB3 server | `/home/rb3/work/2026/xenomai/` |

> 三个上游源码树（`linux-dovetail/`、`qcom/`、`xenomai/`）曾被删除以腾出磁盘空间。
> 精确版本、恢复命令与验证方法见 **[notes/recovery-inventory.md](notes/recovery-inventory.md)**。

## My Role (Claude Code / Claude in this project)

- Linux kernel expert, experienced in cross-kernel merging, interrupt subsystems,
  SoC BSP porting (Rockchip RK3576), device tree, kernel debugging
- Familiar with Qualcomm-adjacent patterns (remoteproc, IPA, BCL, msm-pm)
- Have worked with Yocto layers and bitbake recipes
- This is a commercial engagement — we deliver working code, not research
- Speed matters: prioritize pragmatic solutions over perfection
- Richard 读中文回复，可能用英文提问；我用中文回答，代码和命令保持英文

## Phase 1 Analysis (2026-05-08) — Dovetail 补丁覆盖范围

### 数据概览

- 基线: `a30cd70ab75a` (v6.6.69) → HEAD: `8e9ce988b9b4`
- 171 个非 merge commit，**399 文件**，+16,169 / -1,483 行
- patches-dovetail/ 中: 171 个 commit patch + 8 个 merge ref + 1 个 combined diff

### Dovetail 的四层架构（由上到下）

```
Layer 4: 用户态 API (UAPI)
  └─ include/uapi/asm-generic/dovetail.h, include/uapi/linux/clocksource.h

Layer 3: Dovetail 交替调度 (oob 域入口/出口)
  └─ kernel/dovetail.c (+463 NEW), kernel/entry/common.c (+180)
  └─ include/linux/dovetail.h (+343 NEW)

Layer 2: IRQ Pipeline (两阶段中断管道：in-band / out-of-band)
  └─ kernel/irq/pipeline.c (+1909 NEW) + chip.c (+516)
  └─ include/linux/irq_pipeline.h + irqstage.h + spinlock_pipeline.h
  └─ kernel/locking/pipeline.c (+231 NEW) — pipeline-aware 锁

Layer 1: 架构适配 (ARM64/ARM/x86 的 syscall/trap/fpu 重路由)
  └─ arch/*/kernel/{entry-*, irq_pipeline.c, signal, smp, traps}
```

### 核心新文件 (32 个)

| 类别 | 文件 |
|------|------|
| 头文件 | `include/{linux/irqstage.h (+368), dovetail.h (+343), spinlock_pipeline.h (+387), irq_pipeline.h}` |
| | `include/dovetail/{irq,mm_info,net,netdevice,poll,spinlock,thread_info}.h` |
| | `arch/{arm,arm64,x86}/include/asm/{dovetail.h, irq_pipeline.h}` |
| 实现 | `kernel/dovetail.c` (+463), `kernel/irq/pipeline.c` (+1909), `kernel/time/tick-proxy.c` (+466) |
| | `kernel/locking/pipeline.c` (+231), `kernel/irq/irqptorture.c` (+326) |
| | `arch/{arm,arm64,x86}/kernel/irq_pipeline.c` |

### 为 Phase 2 准备：高冲突风险区域

在 QCOM 6.6.119 上打 dovetail 补丁时，以下文件最可能冲突：

| 优先级 | 文件 | 原因 |
|--------|------|------|
| 🔴🔴🔴 | `arch/arm64/kernel/entry-common.c` (+274) | 系统调用入口重路由，QCOM BSP 可能修改 syscall 逻辑 |
| 🔴🔴🔴 | `arch/arm64/kernel/fpsimd.c` (+216) | FP/SIMD 交替调度，QCOM 可能有 vendor fp 改动 |
| 🔴🔴 | `arch/arm64/kernel/smp.c` (+108) | SMP IPI 扩展，可能和 QCOM msm-pm 相关 |
| 🔴🔴 | `kernel/sched/core.c` (+326) | 调度器 oob awareness，两棵树都重度修改 |
| 🔴🔴 | `kernel/irq/chip.c` / `manage.c` | 中断子系统，冲突高发区 |
| 🔴 | `drivers/pinctrl/pinctrl-msm.c` | dovetail 已改（patch 0033），QCOM BSP 也有改动 |
| 🔴 | `drivers/spmi/spmi-pmic-arb.c` | QCOM PMIC 仲裁器（patch 0034），同样双向改动 |
| 🔴 | `kernel/printk/printk.c` | QCOM 可能有自己的 logging 扩展 |
| 🟡 | `include/linux/` 多个头文件 | 宏冲突，通常容易解决（加 `#ifdef CONFIG_DOVETAIL`） |

### 概念理解进度

- [x] IRQ pipeline — 两阶段中断管道，oob → in-band
- [x] Dovetail — 在 pipeline 上实现交替调度
- [x] OOB — 高优先级的"带外"执行域
- [x] RTnet vs dovetail oob 网络的两条路径
- [x] 改了什么，哪些文件高风险
- [ ] git am 冲突处理实战经验（Step 1 中获取）
- [ ] QCOM-specific 适配判断力（Step 2-3 中获取）

→ 操作指南见 **[STEP-BY-STEP.md](STEP-BY-STEP.md)**

---

## Current State — ✅ PROJECT COMPLETED (2026-05-27)

**最终交付**: `meta-qcom-xenomai` **v0.3** — https://github.com/vewe-richard/meta-qcom-xenomai/commits/v0.3/
（私有仓库，用 `git@github.com:vewe-richard/meta-qcom-xenomai.git` 克隆；本地副本在 `meta-qcom-xenomai/`）

客户 Jonathan 确认 **移除 `CONFIG_PROVE_LOCKING=y`（选中 `CONFIG_LOCKDEP`）后内核正常启动**。
Xenomai kconf-checklist 明确建议 `CONFIG_LOCKDEP=n`，v0.3 的 `xenomai.cfg` 已固化。

### 通用进度

- [x] All repos cloned (both Laptop and RB3 server)
- [x] Versions identified: dovetail 6.6.69, qcom 6.6.119
- [x] Reference layer (meta-qcom-realtime) analyzed
- [x] **Phase 1 done**: 提取 Dovetail 补丁 (171 patches + 8 merge refs + 1 combined diff)
- [x] 板子已确认: RB3 Gen2 Vision Kit, QIMP SDK, 当前内核 6.6.28
- [x] RB3 server (`rb3dev`) 可通过 SSH 访问，并通过 USB+WiFi 继电器控制板子
- [x] **Step 0**: linux-dovetail x86_64 + Xenomai 基线验证 (在 QEMU 跑 latency) — 已完成 2026-05-16
- [x] **Step 1**: qcom x86_64 练手 (熟悉 git am 冲突处理) — 跳过, 直接 ARM64
- [x] **Step 2**: qcom ARM64 正式打补丁 — ✅ Dovetail + Xenomai Cobalt 编译通过并启动
- [x] **Step 3**: 编译通过 + QCOM 特有适配 — ✅ latency ~20µs on RB3 Gen2
- [x] **Phase 0**: Yocto QLI 1.8 基线 image 构建 — ✅ `qcom-minimal-image` 构建+烧录验证
- [x] **Step 4**: Yocto layer 化 — ✅ 2026-05-27 交付 v0.3（prepare-kernel.sh 拆分、合并 Xenomai 3.2 配置与 kconfig-checklist）
- [x] **最终验收**: 客户确认内核启动成功，latency ~20µs

### 最终交付物（v0.3，2026-05-27）

| 项目 | 内容 |
|------|------|
| 仓库 | `git@github.com:vewe-richard/meta-qcom-xenomai.git`（私有，tag `v0.1`/`v0.2`/`v0.3`）|
| 内核 recipe | `recipes-kernel/linux/linux-qcom-custom-dovetail_6.6.bb`（基于 `linux-qcom-custom`，Dovetail 补丁与 Cobalt 分离应用）|
| 补丁 | `patches/` 共 176 个：171 Dovetail + 0174/0177 交叉编译修复 + **0176 QCOM GIC deferred IRQ replay 根治** |
| 配置 | `dovetail.cfg`（`IRQ_PIPELINE`/`DOVETAIL`）、`xenomai.cfg`（`XENOMAI`、kconfig-checklist、`LOCKDEP=n`、`NO_HZ_FULL`、`HZ_1000`、客户 3.2 遗留选项）|
| 用户态 | `recipes-xenomai/xenomai/xenomai_3.3.bb`，源码交叉编译（非预编译包），`SRCREV` 已固定 |
| 验证 | `uname -r` 含 `DOVETAIL`；`dmesg` 有 `IRQ pipeline: high-priority Xenomai stage added.`；Cobalt v3.3.3；`cat /proc/xenomai/version`；`latency` ~20µs |

**Boot hang 结论（已解决）**：
1. `CONFIG_PROVE_LOCKING=y` → 选中 `CONFIG_LOCKDEP`，与 Dovetail pipeline 不兼容，导致启动挂死；置 `n` 即可。
2. QCOM GICv2/v3 对所有 IRQ 设置 `irqd_set_handle_enforce_irqctx()`，deferred in-band replay 时 `is_hardirq()` 误判，arch_timer PPI 等 percpu IRQ 被静默丢弃 — 由 **patch 0176** 三处修复（`irqdesc.c`/`chip.c`）。
   详细分析：`notes/debug/dovetail-boot-hang-irq-pipeline-analysis.md`

### 板子访问（从 RB3 server）

板子通过 RB3 server 的 USB 直连，支持 ADB 和 WiFi 继电器控制。

→ 详细操作命令见 **[STEP-BY-STEP.md](STEP-BY-STEP.md)** 和 **[notes/boardcontrol/REMOTE-ACCESS.md](notes/boardcontrol/REMOTE-ACCESS.md)**

→ 内核编译与 initramfs 部署见 **[notes/boardcontrol/qcom-kernel-build-and-deploy.md](notes/boardcontrol/qcom-kernel-build-and-deploy.md)**

→ Yocto Phase 0 构建见 **[notes/boardcontrol/phase0-baseline-image-validation.md](notes/boardcontrol/phase0-baseline-image-validation.md)**

### Yocto Workspace (rb3dev)

| 项目 | 路径 |
|------|------|
| Workspace | `~/xenomai-test/` |
| Layers | `~/xenomai-test/layers/` |
| Build output | `~/xenomai-test/build-qcom-wayland/` |
| Deploy images | `~/xenomai-test/build-qcom-wayland/tmp-glibc/deploy/images/qcs6490-rb3gen2-vision-kit/qcom-minimal-image/` |
| Build cmd | `cd ~/xenomai-test && EXTRALAYERS="meta-qcom-realtime meta-qcom-test" MACHINE=qcs6490-rb3gen2-vision-kit DISTRO=qcom-wayland source setup-environment && bitbake qcom-minimal-image` |
