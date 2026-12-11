# RB3 Gen2 Remote Access Guide

> **快捷方式**: 大部分操作可用 `./boardctl.sh <cmd>` 完成，参见 `./boardctl.sh help`。
>
> ⚠️ **2026-12-11**: `rb3dev`（45.80.139.198:5522）当前不可达，继电器也不可用。
> 板子直连笔记本的本地流程见 [local-board-runbook.md](local-board-runbook.md)
> 和 `./boardctl-local.sh`。

## Host

SSH to: `rb3@rb3dev` (remote Linux machine with RB3 Gen2 connected via USB)
ssh rb3@45.80.139.198 -p 5522  #pwd: rb3

## Relay Control

Three WiFi relay cards for remote board control:

| Relay | IP | Channel | Purpose |
|-------|----|---------|---------|
| Power | `10.0.198.19` | 1 | RB3 board power on/off |
| F_DL | `10.0.198.20` | 0 | Force Download (QDL mode) button |
| USB Hub | `10.0.198.21` | 0 | USB hub power (all USB devices) |

### Query status

```bash
curl "http://10.0.198.19/relay/1"   # Power relay
curl "http://10.0.198.20/relay/0"   # F_DL relay
curl "http://10.0.198.21/relay/0"   # USB Hub relay
```

### Board Power

```bash
# Power ON
curl "http://10.0.198.19/relay/1?turn=on"

# Power OFF
curl "http://10.0.198.19/relay/1?turn=off"
```

### F_DL Button (Force Download / QDL Mode)

```bash
# Press F_DL
curl "http://10.0.198.20/relay/0?turn=on"

# Release F_DL
curl "http://10.0.198.20/relay/0?turn=off"
```

### USB Hub Power

Controls the USB hub where all USB devices are connected. Power-cycle the hub to recover stuck USB devices without full board power cycle.

```bash
# Hub ON
curl "http://10.0.198.21/relay/0?turn=on"

# Hub OFF
curl "http://10.0.198.21/relay/0?turn=off"
```

## Verify USB Connection After Power On

Board appears on Bus 5 as `05c6:9135` with 3 interfaces (DIAG / QMI / ADB):

```bash
lsusb -t
lsusb | grep Qualcomm
```

Expected: `Bus 005 Device XXX: ID 05c6:9135 Qualcomm, Inc. QCM6490_5e90b593`

## ADB Access

The USB gadget composition does NOT include CDC ACM serial, so no `/dev/ttyUSB*`.
Use ADB instead:

### Setup (one-time)

```bash
sudo apt install adb

sudo tee /etc/udev/rules.d/51-android.rules << 'EOF'
SUBSYSTEM=="usb", ATTR{idVendor}=="05c6", ATTR{idProduct}=="9135", MODE="0666", GROUP="plugdev"
EOF
sudo udevadm control --reload-rules
```

### Connect (every session)

```bash
# Optional: USB power cycle if device not showing
echo 0 | sudo tee /sys/bus/usb/devices/5-1/authorized
sleep 2
echo 1 | sudo tee /sys/bus/usb/devices/5-1/authorized

# Restart adb daemon (fixes "no permissions" after re-plug)
adb kill-server
sudo adb start-server

# Verify & connect
adb devices          # Should show: 5e90b593   device
adb shell            # Enter board shell
```

## Board Info (verified 2026-05-19, via serial console)

| Item | Value |
|------|-------|
| Kit type | **Vision Kit** (not Core Kit) |
| SDK | **QIMP** (Qualcomm Intelligent Multimedia Product) |
| SoC | QCS6490 (Chip Ver 1.0) |
| RAM | 6 GB LP4 DDR (2048MB + 4096MB) |
| UFS | SAMSUNG KM2L9001CM-B518 |
| PMIC | A:2.0 B:1.0 C:2.2 I:1.0 |
| Hypervisor | Gunyah (version: gunyah-0145f4e11) |
| UEFI | 6.0.240605.BOOT.MXF.1.0.c1-00134-KODIAKLA-2 |
| Machine (Yocto) | `qcs6490-rb3gen2-vision-kit` |
| DISTRO | `qcom-wayland 1.0` (systemd-boot 254.4 → UKI) |
| Current kernel | `6.6.28-01890-g350dfd604d2f` (2024-06-19, PREEMPT) |
| USB ID | `05c6:9135` (Normal), `05c6:9008` (QDL/EDL) |
| USB interfaces | DIAG (ff/30) + QMI (ff/70) + ADB (42/01) — no CDC ACM serial |
| Serial adapter | **Prolific PL2303GD** (USB `067b:23a3`) → `/dev/ttyACM0` @ 115200 8N1 |
| Serial access | `sudo cat /dev/ttyACM0` (needs root or `dialout` group) |
| Current issue | Kernel Panic @ 1.85s: "Attempted to kill init!" — board boot loops, ADB unavailable |

To identify on a new board:

```bash
adb shell cat /proc/device-tree/model
# → "Qualcomm Technologies, Inc. Robotics RB3gen2 addons vision mezz platform"

adb shell cat /etc/build | grep qim
# → meta-qcom-qim-product-sdk ... (confirms QIMP, not QIRP)

adb shell uname -a
# Check kernel version
```

## Serial Console

Board UART connected via Prolific PL2303GD USB serial adapter (`067b:23a3` → `/dev/ttyACM0`, 115200 8N1).

```bash
# 实时串口 console
sudo stty -F /dev/ttyACM0 115200
sudo cat /dev/ttyACM0 | tr "\r" "\n"

# 或用 boardctl.sh
./boardctl.sh console

# Power cycle + 抓取完整 boot log
./boardctl.sh serial-boot
```

QDL 模式 (9008) 时串口无输出。

## Troubleshooting

| Symptom | Likely Cause | Fix |
|---------|-------------|-----|
| Board USB (05c6:9135) never appears after power on | Kernel panic during boot (init exit) | Check serial output: `./boardctl.sh serial-boot` |
| Bus 5 empty | RB3 not powered | Power ON relay |
| Device visible but Driver=[none] | Normal, no kernel driver needed | Use ADB, not a bug |
| `adb devices` shows "no permissions" | Missing udev rules or stale daemon | Add udev rules + `adb kill-server && sudo adb start-server` |

## USB Port Power Cycle (Last Resort)

If the board is stuck and won't come out of QDL mode:

```bash
curl "http://10.0.198.20/relay/0?turn=off"   # Release F_DL
curl "http://10.0.198.19/relay/1?turn=off"   # Power off
echo 0 | sudo tee /sys/bus/usb/devices/5-1/authorized   # Disable USB port
echo 1 | sudo tee /sys/bus/usb/devices/5-1/authorized   # Re-enable USB port
```

If USB devices are stuck (enumeration errors, -71 EPROTO) but board is otherwise OK,
power-cycle just the USB hub:

```bash
curl "http://10.0.198.21/relay/0?turn=off"
sleep 3
curl "http://10.0.198.21/relay/0?turn=on"
```
