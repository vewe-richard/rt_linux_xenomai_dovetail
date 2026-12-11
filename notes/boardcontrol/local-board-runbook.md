# 本地板卡接入 Runbook（无 relay / 无远程服务器）

> 日期：2026-12-11
>
> 背景：原 RB3 server（`rb3@45.80.139.198:5522`）已不可达，继电器和板子
> 都不在手边。客户硬件到货后，需要直接用笔记本通过 USB 完成烧录、串口
> 和 ADB 操作。本文记录本机已准备好的工具、操作步骤和到货检查清单。

## 1. 本机就绪状态

| 项目 | 状态 | 位置 / 说明 |
|------|------|-------------|
| `qdl` | ✅ 已编译安装 | `~/tools/qdl/build/qdl` → `~/.local/bin/qdl`，版本 `6b8d3de` |
| `adb` | ✅ 系统自带 | `/usr/bin/adb` |
| USB 依赖 | ✅ | `libusb-1.0` 1.0.27、`libxml-2.0` 2.9.14 |
| PL2303 驱动 | ✅ | `pl2303.ko` 已加载/可加载 |
| `dialout` 组 | ✅ | 当前用户在组内 |
| `picocom` | ⚠️ 未装（`minicom` 可用）| 可选：`sudo apt install picocom` |
| `fastboot` | ⚠️ 未装 | RB3 走 UEFI/QDL，一般不需要；客户板若需要再装 |
| udev 规则 | ⚠️ 待安装 | `notes/boardcontrol/local/99-qcom-rb3.rules` |
| 实际硬件 | ❌ | 等客户寄送 |

qdl 源码与构建环境（需要时重编）：

```bash
cd ~/tools/qdl
~/tools/qdl-venv/bin/meson compile -C build
ln -sf ~/tools/qdl/build/qdl ~/.local/bin/qdl
```

## 2. 一次性配置

```bash
cd <project-root>
./notes/boardcontrol/local/setup-udev.sh
```

脚本会：

- 安装 `99-qcom-rb3.rules` 到 `/etc/udev/rules.d/`；
- reload/trigger udev；
- 检查并（必要时）把当前用户加入 `dialout`；
- 打印 qdl / adb 版本。

规则覆盖：

| USB ID | 用途 |
|--------|------|
| `05c6:9008` / `05c6:900e` | EDL / Firehose（qdl）|
| `05c6:9135` | 正常模式（DIAG + QMI + ADB）|
| `067b:23a3` | PL2303 串口适配器 |

`TAG+="uaccess"` 让当前登录用户无需 `sudo` 访问设备；
`ID_MM_DEVICE_IGNORE` 防止 ModemManager 抢占 QMI/DIAG 接口。

> 若设备已插着，装完规则后重新插拔，或执行：
> `sudo udevadm trigger --subsystem-match=usb --action=change`

## 3. 日常命令

统一入口：`./boardctl-local.sh <command>`

```bash
./boardctl-local.sh status          # USB / 串口 / ADB / qdl 全貌
./boardctl-local.sh wait normal     # 等正常模式 05c6:9135
./boardctl-local.sh wait edl        # 等 EDL 模式 05c6:9008
./boardctl-local.sh usb-reset       # 卡死时重置 USB authorized
./boardctl-local.sh serial          # 打开串口 console
./boardctl-local.sh boot-log 120    # 抓 120 秒启动日志
./boardctl-local.sh enter-qdl       # 打印手动进 EDL 步骤
./boardctl-local.sh adb shell       # ADB
```

串口设备不写死：脚本优先选 `067b:23a3`（PL2303），否则取第一个
`/dev/ttyACM*` 或 `/dev/ttyUSB*`。也可强制：

```bash
SERIAL_DEV=/dev/ttyUSB0 ./boardctl-local.sh serial
```

## 4. 进入 EDL（05c6:9008）

优先尝试软件方式：

```bash
adb reboot edl          # 取决于 bootloader 是否支持
# 或
adb shell reboot edl
```

不支持时手动：

1. 断电（拔 USB-C 供电 / 关电源开关）；
2. 按住 **F_DL**（force-download）不放；
3. 保持按住上电；
4. 约 2 秒后松开；
5. 验证：

```bash
lsusb | grep 05c6:9008
./boardctl-local.sh wait edl
```

注意：

- EDL 下串口无输出，属正常；
- **每次 qdl 烧录前都要重新进一次 EDL**——firehose 完成后会复位板子；
- 没有继电器后，断电/上电需要手动操作（USB-C 线或电源开关）。

## 5. 烧录 QLI 镜像

以 QLI 2.0 的 `qcomflash` 目录为例：

```bash
DIR=~/qli2.0/build/tmp/deploy/images/rb3gen2-core-kit/\
qcom-minimal-image-rb3gen2-core-kit.rootfs.qcomflash

# 1) 先 dry-run，确认 XML/文件都齐全（不需要板子）
./boardctl-local.sh qdl-flash "$DIR" --dry-run

# 2) 板子进 EDL 后正式烧录
./boardctl-local.sh qdl-flash "$DIR"

# 3) 等板子复位回到正常模式
./boardctl-local.sh wait normal
```

实际执行的是：

```bash
qdl flash "$DIR/contents.xml"
```

本机 dry-run 结果（已验证）：

```
flashed 52 partitions (1.5 GiB written ...), applied 78 patches
partition 1 is now bootable
```

要点：

- **必须用绝对路径**：qdl `6b8d3de` 对相对路径 `contents.xml` 会拼错
  路径（会去找 `contents.xml/./prog_firehose_ddr.elf`）；
- `contents.xml` 里已声明 `storage_type="ufs"`，一般不需要 `-s ufs`；
- 若板子不在 EDL，脚本会拒绝执行；
- 烧录完成后板子自动复位，串口会重新输出启动日志。

## 6. 串口 console

```bash
./boardctl-local.sh serial              # picocom/minicom 交互
./boardctl-local.sh boot-log 120        # 抓 120 秒到 boot-*.log
```

等价的原始命令：

```bash
sudo stty -F /dev/ttyUSB0 115200 raw -echo
sudo cat /dev/ttyUSB0
```

如果提示权限不足：确认在 `dialout` 组（重新登录生效），或检查 udev 规则。

## 7. ADB

```bash
./boardctl-local.sh adb devices
./boardctl-local.sh adb shell
```

RB3 正常模式的 USB ID 是 `05c6:9135`，ADB serial 预期 `5e90b593`
（仅作参考，客户板会不同）。

ADB 卡住时：

```bash
./boardctl-local.sh usb-reset
adb kill-server
adb start-server
adb devices
```

仍不行则拔插 USB 线；必要时用 USB Hub 断电（有 Hub 的话）。

## 8. 烧录后验证

串口或 ADB 下检查：

```bash
uname -r
# 期望包含 DOVETAIL

dmesg | grep -i "IRQ pipeline"
# 期望: IRQ pipeline enabled
#       IRQ pipeline: high-priority Xenomai stage added.

dmesg | grep -i Cobalt
cat /proc/xenomai/version
latency -P 99 -T 300
```

板级第一轮重点（详见
[../qli2.0/gic-deferred-replay-6.18-analysis.md](../qli2.0/gic-deferred-replay-6.18-analysis.md)）：

- `cat /proc/interrupts` 看 arch timer 计数是否在各 CPU 持续增长；
- `dmesg` 不应出现 `hard irqs on posting`、`Spurious percpu IRQ`；
- PCIe MSI 设备（Wi-Fi/NVMe）下观察是否卡顿——ITS 锁的 oob 问题。

## 9. 常见故障

| 现象 | 处理 |
|------|------|
| `lsusb` 看不到板子 | 换线/换口；确认供电；EDL 下串口无输出是正常的 |
| qdl 报权限错误 | 装 udev 规则、重新插拔；确认不在 ModemManager 手里 |
| qdl 找不到设备 | `lsusb -d 05c6:9008`；重新进 EDL（每次烧录都要）|
| qdl 中途失败 | firehose 会复位；重新进 EDL，再跑一次 |
| ADB 不显示 device | `usb-reset` → `adb kill-server` → 重插 |
| 串口无输出 | 确认 115200 8N1；确认选对 tty（PL2303 常是 ttyUSB*）|
| 板子起不来 | PBL 永远支持 EDL；重新 QDL 烧录即可恢复 |

## 10. 客户硬件到货检查清单

硬件到了先记录，不要假设和 RB3 Gen2 一样：

- [ ] 板型 / SoC 型号（丝印、DT model、`/proc/cpuinfo`）
- [ ] USB ID（正常模式 / EDL 模式）与接口组成
- [ ] 串口适配器型号、设备节点、波特率
- [ ] 启动介质（UFS/eMMC/NVMe/SD）与分区布局
- [ ] 引导链（XBL/UEFI/UKI？是否有 secure boot）
- [ ] 电源要求（电压/电流、USB-C PD？）
- [ ] 按键定义（F_DL / reset / power）
- [ ] 完整启动日志（`boot-log`）
- [ ] 是否有原理图 / DTS / BSP 文档

## 11. 与旧 RB3-server 流程的差异

| 项目 | 旧流程（RB3 server）| 本地流程 |
|------|---------------------|----------|
| 电源 | WiFi 继电器 | 手动断电/上电 |
| F_DL | 继电器 | 手动按住 |
| USB Hub 复位 | 继电器 | 拔插 / `usb-reset` |
| 串口 | 服务器上的 ttyACM0 | 本机自动探测 ttyUSB*/ttyACM* |
| qdl | 服务器 `/usr/bin/qdl` | 本机 `~/.local/bin/qdl` 6b8d3de |
| 远程 | SSH | 本机直连 |

旧文档仍可参考命令细节，但继电器相关步骤需要替换：
`notes/boardcontrol/qdl-recovery-and-kernel-test.md`
`notes/boardcontrol/NOTES-rb3-board-control.md`

## 12. 当前验证边界

没有硬件，以下已在本机验证：

- qdl 编译、版本、`qdl flash contents.xml` 对 QLI 2.0 包的 dry-run
  （52 分区 / 1.5 GiB / 78 patches）；
- `boardctl-local.sh status` / `help` / `qdl-flash --dry-run` / 语法检查；
- udev 规则内容与安装脚本（未执行 sudo）。

未验证（需硬件）：

- 实际 EDL 枚举与烧录；
- 串口设备命名（取决于适配器）；
- 客户板的电源/按键/分区差异。
