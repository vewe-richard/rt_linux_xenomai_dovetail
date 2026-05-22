# QLI 烧录 — RB3 Gen2 Vision Kit

**日期**: 2026-05-19
**最终结果**: QLI 1.8 烧录成功，板子正常运行
**关键发现**: QLI 1.4 XBL 有 Error 65 不兼容，QLI 1.8 XBL 修复了此问题

## 尝试过的固件

| # | 固件 | 机器配置 | QLI | Kernel | 结果 |
|---|------|---------|-----|--------|------|
| 1 | `x86-qcom-6.6.65-QLI.1.4-Ver.1.1_qim-product-sdk-1.1.2.zip` | Core Kit | 1.4 | 6.6.65 | Error 65 → EDL |
| 2 | `qcs6490-rb3gen2-vision-kit/` (同上版本) | Vision Kit | 1.4 | 6.6.65 | Error 65 → EDL |

两者都报完全相同的错误：`Error code 65 at boot_platforminfo.c Line 76`。

## 板子变更前状态

- Kernel: `6.6.28-01890-g350dfd604d2f` (2024-06-19, PREEMPT)
- 原厂 XBL: `BOOT.MXF.1.0.c1-00134-KODIAKLA-2` (2024-06-05)
- 问题: `Kernel panic - not syncing: Attempted to kill init! exitcode=0x00000200`
- ADB: 不可用（panic 在 USB gadget 初始化之前）
- 串口: `/dev/ttyACM0` @ 115200 (Prolific PL2303GD)

## Error 65 深度分析

### 关键发现

```diff
- 原厂 XBL (c1-00134, Jun 2024): 没有 Error 65 检查，正常启动
+ QLI 1.4 XBL (c1-00312.1, Mar 2025): 新增 Error 65，fatal → EDL
```

原厂固件 (`BOOT.MXF.1.0.c1-00134-KODIAKLA-2`) 的完整串口 boot log **没有任何 Error 65**。
QLI 1.4 固件 (`BOOT.MXF.1.0.c1-00312.1-KODIAKLA-3`) 的 boot log 在 `boot_platforminfo.c:76` 触发 Error 65。

### 已排除的假设

| 假设 | 结论 |
|------|------|
| Core Kit vs Vision Kit 固件不匹配 | ✗ 排除 — 两种固件同样 Error 65 |
| OEM Config Row fuse 值异常 | ✗ 排除 — 原厂和 QLI 1.4 都读到全零值 |
| CDT 平台 ID 变化 | ✗ 排除 — 都是 `Platform ID:32, Major:1, Minor:0, Subtype:2` |

### 结论

**QLI 1.4 的 XBL 代码变更了 `boot_platforminfo.c` 的处理逻辑** — 可能是针对新版硬件修订的检查，
对这块早期工程板不兼容。不是配置问题，是固件代码层面的不兼容。

### Boot Log (QLI 1.4, 两次尝试均相同)

```
SBL1 BUILD @ 10:33:58 on Mar 19 2025
UFS INQUIRY ID: SAMSUNG KM2L9001CM-B518 0700
CDT Version:3,Platform ID:32,Major ID:1,Minor ID:0,Subtype:2
...
Error code 65 at boot_platforminfo.c Line 76
  func_addr: 1481E434
  func_addr: 1481D8BC
sbl_error_handler: copied boot regions to crash dump region
boot_error_handler: Ramdump allowed. Trying to enter DLOAD
boot_dload_entry
EDL: sbl1_dload_entry: dload_entry_count > 1
Enter emergency download
```

---

## QDL 烧录实操经验

### QDL 工具

- 已安装: `/usr/bin/qdl`
- 用法: `sudo qdl <prog_firehose.elf> <rawprogram0.xml> <patch0.xml> [<rawprogram1.xml> <patch1.xml> ...]`
- 支持多对 rawprogram/patch 同时传入

### Firehose 超时问题 — 核心难点

**本质**: `prog_firehose_ddr.elf` 有内部看门狗超时（~45-60 秒）。大文件刷完后 firehose 断开连接，
后续 rawprogram 条目被跳过。

**现象**:
```
[PROGRAM] flashed "efi" successfully at 12192kB/s
LOG: INFO: Binary build qdl: firehose operation timed out
```
— 只有 rawprogram0 的第一个条目 (efi) 被刷入，后续条目 (persist, system, GPT) 全部跳过。

**已验证的分批刷入流程**:

```bash
# === 进入 QDL 模式 ===
# 方法: F_DL ON → 断电 5s → 上电 → 等 15s → F_DL OFF
# 验证: lsusb | grep "05c6:9008"

# Step 1: 刷 firmware 分区（文件小，不会超时）
sudo qdl prog_firehose_ddr.elf \
  rawprogram1.xml patch1.xml \
  rawprogram2.xml patch2.xml \
  rawprogram4.xml patch4.xml

# Step 2: 刷 efi（完成后会超时，但 efi 数据已写入）
# 重新进入 QDL（必须！firehose 复位了板子）
sudo qdl prog_firehose_ddr.elf rawprogram0.xml patch0.xml

# Step 3: 补刷 GPT 表（重新进入 QDL）
# 创建只含 GPT 的自定义 rawprogram（不含 efi/system 等大文件）
sudo qdl prog_firehose_ddr.elf \
  rawprogram0-gpt.xml patch0.xml \
  rawprogram3.xml patch3.xml \
  rawprogram5.xml patch5.xml
```

### efi.bin 瘦身

原 `efi.bin` 是 512MB FAT32 镜像 (4096-byte sectors)，实际只含 **41MB 有效数据**：

| 文件 | 大小 | 说明 |
|------|------|------|
| `EFI/BOOT/bootaa64.efi` | 102KB | UEFI bootloader |
| `ostree/poky-.../vmlinuz-6.6.65-...` | 41MB | Linux 内核 (UKI) |
| `loader/entries/ostree-1+3.conf` | 904B | systemd-boot 配置 |

瘦身步骤:
```bash
dd if=/dev/zero of=efi_small.bin bs=1M count=64
mkfs.vfat -F 32 -S 4096 efi_small.bin
mount -o loop efi.bin /tmp/orig
mount -o loop efi_small.bin /tmp/small
cp -a /tmp/orig/* /tmp/small/
# → 64MB, 刷入 ~6 秒
```

### UFS 分区布局 (LUN 结构)

| LUN | 用途 | 内容 |
|-----|------|------|
| 0 | 主存储 | efi (ESP), persist, system (rootfs, 8.1GB) |
| 1 | Boot slot A | xbl_a, xbl_config_a |
| 2 | Boot slot B | xbl_a, xbl_config_a |
| 3 | 特殊用途 | cdt (128KB, `filename=""` — 仅擦除), GPT |
| 4 | 固件 | aop, dtb (65MB), uefi, tz, hyp, devcfg, qupfw, uefisecapp, imagefv, shrm, multiimgoem, cpucp, toolsfv (含 slot A+B 双份) |
| 5 | 特殊用途 | GPT only |

### system.img

- `system.img` 8.1GB，`size_in_KB="0"` 表示 QDL 用实际文件大小
- 刷入需要 ~11 分钟，远超 firehose 超时
- **不能用 QDL 刷** — 需用 fastboot 或板子启动后用 `dd`
- 本次未刷入 system.img

---

## 可用的 QLI 版本 (Codelinaro)

### Vision Kit 专用 (qimpsdk)

下载路径: `https://artifacts.codelinaro.org/artifactory/qli-ci/flashable-binaries/qimpsdk/qcs6490-rb3gen2-vision-kit/`

| QLI | Kernel | SDK Ver | URL (x86) |
|-----|--------|---------|-----------|
| 1.4 | 6.6.65 | 1.1.1 | `x86-qcom-6.6.65-QLI.1.4-Ver.1.0_qim-product-sdk-1.1.1.zip` |
| 1.4 | 6.6.65 | 1.1.2 | `x86-qcom-6.6.65-QLI.1.4-Ver.1.1_qim-product-sdk-1.1.2.zip` ← 当前 |
| 1.5 | 6.6.90 | 2.0.1 | `x86-qcom-6.6.90-QLI.1.5-Ver.1.1_qim-product-sdk-2.0.1.zip` |
| 1.6 | 6.6.97 | 2.1.1 | `x86-qcom-6.6.97-QLI.1.6-Ver.1.2.1_qim-product-sdk-2.1.1.zip` |
| 1.7 | 6.6.116 | 2.2.1 | `x86-qcom-6.6.116-QLI.1.7-Ver.1.1_qim-product-sdk-2.2.1.zip` |
| **1.8** | **6.6.119** | 2.3.1 | `x86-qcom-6.6.119-QLI.1.8-Ver.1.1_qim-product-sdk-2.3.1.zip` |

### 其他路径

| 路径 | 内容 |
|------|------|
| `hwe/qcm6490/x86/` | `qcom-6.6.28-QLI.1.1-Ver.1.0.zip` — kernel 6.6.28 匹配原厂 |
| `meta-qcom/rb3gen2-core-kit/` | QLI 2.0 RC1~RC3 (kernel 6.18) — 最新，但只有 Core Kit |

---

## 磁盘空间

当前: 58GB (LVM), 已用 36GB, 剩余 19GB
VLM 空闲: ~58GB（PV 117GB，LV 仅 58GB）

```bash
sudo lvextend -L +50G /dev/ubuntu-vg/ubuntu-lv
sudo resize2fs /dev/ubuntu-vg/ubuntu-lv
```

---

## 经验教训

1. **Firehose 超时是 QDL 刷大文件的硬限制** — 分批刷入 + GPT 补丁是唯一方案
2. **efi.bin 可瘦身** — 512MB FAT32 只有 41MB 数据，精简到 64MB 后 6 秒刷完
3. **system.img (8.1GB) 不能用 QDL** — 必须用 fastboot 或 `dd`
4. **GPT 表可单独刷** — 创建只含 GPT 条目的自定义 rawprogram
5. **QLI 版本的 XBL 行为不同** — 同是 Vision Kit 固件，新旧 XBL 对 platform info 校验策略不同
6. **每次 QDL 运行后板子被 firehose 复位** — 必须重新进入 QDL 才能继续刷
7. **`prog_firehose_lite.elf` 和 `prog_firehose_ddr.elf` 超时行为相同** — 不能解决大文件问题
8. **文件名 `x86-qcom-` 中的 x86 指 host tools** — 固件本身仍是 ARM64

## QLI 1.8 成功烧录

### 固件信息

| 项目 | 值 |
|------|------|
| 下载 URL | `https://artifacts.codelinaro.org/artifactory/qli-ci/flashable-binaries/qimpsdk/qcs6490-rb3gen2-vision-kit/x86-qcom-6.6.119-QLI.1.8-Ver.1.1_qim-product-sdk-2.3.1.zip` |
| QLI 版本 | **1.8** |
| 内核版本 | **6.6.119** |
| 机器配置 | `qcs6490-rb3gen2-vision-kit` |
| XBL 版本 | `BOOT.MXF.1.0.c1-00475-KODIAKLA-1` (Mar 6 2026) |
| UEFI 版本 | `6.0.260306.BOOT.MXF.1.0.c1-00475-KODIAKLA-1` |

### 烧录步骤（同已验证流程）

```
Step 1: 进入 QDL → 刷 rawprogram1,2,4 (firmware) → 成功
Step 2: 重进 QDL → 刷 rawprogram0 (efi, 512MB ESP) → efi 成功, 超时
Step 3: 重进 QDL → 刷 GPT-only (LUN 0,3,5) → 全部成功
```

总 QDL 运行次数: 3 次
总耗时: ~5 分钟（不含等待 QDL 进入时间）

### 结果

| 项目 | 旧值 | 新值 |
|------|------|------|
| 内核 | `6.6.28` (Jun 2024) | **`6.6.119`** (Mar 2026) |
| QLI | 1.0 | **1.8** |
| XBL | `c1-00134-KODIAKLA-2` | **`c1-00475-KODIAKLA-1`** |
| MACHINE | Vision Kit | Vision Kit |
| PREEMPT | 是 | 是 |
| ADB | 不可用 (kernel panic) | **5e90b593 device** |
| USB | 不可用 | **05c6:9135** |
| Kernel Panic | `Attempted to kill init!` | **已修复** |
| 启动链 | PBL→SBL1→Hyp→UEFI→panic | **PBL→SBL1→Hyp→UEFI→Linux 全链路 OK** |

### 关键意义

**6.6.119 正是要打 Dovetail 补丁的目标内核版本。** 板子现在处于可直接工作的基线状态，
可以开始 Phase 2 (ARM64 Dovetail 补丁应用) 和后续内核替换测试。

---

## 下一步

- [x] QLI 1.8 Vision Kit 烧录成功 — **kernel 6.6.119 就位**
- [ ] Phase 2: 在 qcom 6.6.119 上打 Dovetail 补丁
- [ ] 编译 Dovetail 内核并用 `boardctl.sh push-kernel` 或 QDL 替换板子内核
- [ ] Xenomai latency 测试
