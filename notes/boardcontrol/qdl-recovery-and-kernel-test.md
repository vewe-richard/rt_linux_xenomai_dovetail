# QDL Recovery & Kernel Replacement — RB3 Gen2 Vision Kit

**Date**: 2026-05-20

This document covers two essential workflows:
1. **QDL Recovery** — restoring the board to a working state when it won't boot
2. **Kernel Replacement** — pushing and testing a new kernel image

## QDL Recovery

When the board is stuck in a kernel panic loop with no ADB access, QDL (Qualcomm
Device Loader) is the recovery method. The board's PBL (Primary Boot Loader in ROM)
always supports entering EDL mode (USB ID `05c6:9008`) regardless of UFS contents.

### Prerequisites

- QDL tool: `/usr/bin/qdl` (installed on rb3dev)
- Original firmware: `/home/rb3/jiang/target/qcs6490-rb3gen2-vision-kit/qcom-multimedia-image/`
- Relay access: `boardctl.sh` or direct `curl` commands

### Step 1: Enter EDL (9008) Mode

```bash
# Method A: Using boardctl.sh (interactive)
./boardctl.sh enter-qdl

# Method B: Direct relay commands (scriptable)
curl -s "http://10.0.198.20/relay/0?turn=on"   # Press F_DL
sleep 2
curl -s "http://10.0.198.19/relay/1?turn=off"  # Power off
sleep 8
curl -s "http://10.0.198.19/relay/1?turn=on"   # Power on
sleep 20
curl -s "http://10.0.198.20/relay/0?turn=off"  # Release F_DL

# Verify
lsusb | grep "05c6:9008"
# Expected: Bus 004 Device XXX: ID 05c6:9008 Qualcomm, Inc. Gobi Wireless Modem (QDL mode)
```

### Step 2: Flash the ESP Partition (efi.bin)

```bash
cd /home/rb3/jiang/target/qcs6490-rb3gen2-vision-kit/qcom-multimedia-image

sudo qdl prog_firehose_ddr.elf rawprogram0.xml patch0.xml
```

> **Note**: `efi.bin` is 512MB. The firehose programmer has an internal timeout
> (~45-60s). After efi flashes successfully, the firehose disconnects.
> The GPT tables for LUN 0 in rawprogram0 are skipped. This is expected.

### Step 3: Re-enter EDL and Flash GPT Tables

```bash
# Re-enter EDL mode (same as Step 1)
curl -s "http://10.0.198.20/relay/0?turn=on"
sleep 2
curl -s "http://10.0.198.19/relay/1?turn=off"
sleep 8
curl -s "http://10.0.198.19/relay/1?turn=on"
sleep 20
curl -s "http://10.0.198.20/relay/0?turn=off"

# Flash GPT tables only (tiny files, completes in seconds)
# Uses custom rawprogram0-gpt.xml that contains only GPT entries
sudo qdl prog_firehose_ddr.elf \
  rawprogram0-gpt.xml patch0.xml \
  rawprogram3.xml patch3.xml \
  rawprogram5.xml patch5.xml
```

> **Important**: A fresh EDL entry is required before EACH QDL invocation.
> The firehose resets the board after every run (`bsp_target_reset()`).

### Step 4: Wait for Normal Boot

```bash
# Board reboots after GPT flash. Wait ~30s.
lsusb | grep "05c6:9135"
# Expected: Bus 004 Device XXX: ID 05c6:9135 Qualcomm, Inc. qcs6490-rb3gen2-vision-kit

adb devices
# Expected: 5e90b593   device
```

### Why Two-Step Flashing Is Needed

```
QDL run 1: rawprogram0.xml (LUN 0)
  ├─ efi.bin (524MB) ─ flashed successfully ✓
  ├─ persist ─ skipped (firehose timeout)
  ├─ system.img ─ skipped
  ├─ PrimaryGPT ─ skipped
  └─ BackupGPT ─ skipped

QDL run 2: GPT-only (LUNs 0,3,5)
  ├─ LUN 0 PrimaryGPT  ─ flashed ✓
  ├─ LUN 0 BackupGPT   ─ flashed ✓
  ├─ LUN 3 PrimaryGPT  ─ flashed ✓
  ├─ LUN 3 BackupGPT   ─ flashed ✓
  ├─ LUN 5 PrimaryGPT  ─ flashed ✓
  └─ LUN 5 BackupGPT   ─ flashed ✓
```

### Custom rawprogram0-gpt.xml

This file must be created once in the firmware directory:

```xml
<?xml version="1.0" ?>
<data>
  <program start_sector="0" size_in_KB="24.0"
    physical_partition_number="0" partofsingleimage="true"
    file_sector_offset="0" num_partition_sectors="6"
    readbackverify="false" filename="gpt_main0.bin" sparse="false"
    start_byte_hex="0x0" SECTOR_SIZE_IN_BYTES="4096" label="PrimaryGPT"/>
  <program start_sector="NUM_DISK_SECTORS-5." size_in_KB="20.0"
    physical_partition_number="0" partofsingleimage="true"
    file_sector_offset="0" num_partition_sectors="5"
    readbackverify="false" filename="gpt_backup0.bin" sparse="false"
    start_byte_hex="(4096*NUM_DISK_SECTORS)-20480." SECTOR_SIZE_IN_BYTES="4096"
    label="BackupGPT"/>
</data>
```

---

## Kernel Replacement

Replace the running kernel with a newly compiled one.

### Boot Layout (QLI 1.8 OSTree)

```
ESP: /dev/sda1 (vfat, 512MB, mounted at /boot on running system)
├── EFI/BOOT/bootaa64.efi                    ← UEFI bootloader
├── loader/entries/ostree-1+3.conf           ← systemd-boot config
└── ostree/poky-<hash>/
    ├── vmlinuz-6.6.119-...                  ← Kernel image (~36MB)
    └── initramfs-6.6.119-...img             ← Initrd (~1.2MB)
```

The bootloader entry references:
```
linux /ostree/poky-<hash>/vmlinuz-6.6.119-...
initrd /ostree/poky-<hash>/initramfs-6.6.119-...img
```

### Replacing the Kernel

```bash
cd ./qcom

# Step 1: Push to board tmpfs (vfat ESP writes can be unreliable)
adb push arch/arm64/boot/Image /var/volatile/new-image

# Optional: push updated initrd too
adb push /tmp/initrd.img /var/volatile/new-initrd

# Step 2: Mount ESP and replace files with sync
KERNEL="/mnt/ostree/poky-71d571264472a28e4d246c1bc728aad56fc143f40eb1b8257d233f728024c358/vmlinuz-6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty"
INITRD="/mnt/ostree/poky-71d571264472a28e4d246c1bc728aad56fc143f40eb1b8257d233f728024c358/initramfs-6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty.img"

adb shell "
mount /dev/sda1 /mnt
cp /var/volatile/new-image $KERNEL
cp /var/volatile/new-initrd $INITRD
sync
umount /mnt
"

# Step 3: Power cycle
curl -s "http://10.0.198.19/relay/1?turn=off"
sleep 5
curl -s "http://10.0.198.19/relay/1?turn=on"
```

> **Critical**: Always `mount ESP → cp → sync → umount`. Never push directly to
> `/boot/ostree/...` with adb push — vfat filesystem writes via adb are unreliable
> and may silently fail, leaving the old kernel in place.

### Verifying the New Kernel

```bash
# Via serial console (most reliable):
sudo screen /dev/ttyACM0 115200

# Expected output:
# === initramfs ready ===
# Kernel: Linux version 6.6.119-...
# Found /dev/sda3 after 1s
# OSTree deployment: /newroot/ostree/deploy/...
# Switching root to OSTree deployment...
# qcs6490-rb3gen2-vision-kit login:

# Via ADB (if USB gadget is working):
adb shell "uname -r"
# Expected: 6.6.119-...-16547-g380a343250d3-dirty
```

### If the New Kernel Panics

1. The board will boot-loop. USB gadget (05c6:9135) won't appear.
2. Serial console will show the panic reason.
3. Recover via QDL (see above), fix the issue, push again.
4. Common causes:
   - Forgot to push initrd alongside the kernel
   - Init script has wrong OSTree hash
   - Watchdog not disabled (CONFIG_QCOM_WDT)
   - Missing initramfs busybox symlinks (cttyhack, switch_root)

### Fast Iteration Cycle

```
QDL restore (2 min)
  → wait for ADB (40s)
  → push kernel+initrd (10s)
  → power cycle (5s)
  → check serial (30s)
Total: ~4 min per iteration
```

---

## UFS LUN Layout (QCS6490)

| LUN | Purpose | Contents |
|-----|---------|----------|
| 0 | Main storage | efi (ESP), persist, system (rootfs, 8.1GB) |
| 1 | Boot slot A | xbl_a, xbl_config_a |
| 2 | Boot slot B | xbl_a, xbl_config_a |
| 3 | Misc | cdt, GPT |
| 4 | Firmware | aop, dtb (65MB), uefi, tz, hyp, devcfg, qupfw, uefisecapp, imagefv, shrm, multiimgoem, cpucp, toolsfv (slots A+B) |
| 5 | Misc | GPT only |

QDL flashing targets each LUN independently via separate rawprogram XML files.

## Troubleshooting

| Symptom | Cause | Fix |
|---------|-------|-----|
| QDL device not appearing after EDL entry | Timing or USB hub issue | Re-enter EDL, wait longer, try resetting USB hub |
| `qdl` exits immediately with no output | Firehose from previous run stuck | Re-enter EDL (full power cycle with F_DL) |
| efi flashes but GPT doesn't | Firehose timeout (~45s) | Second EDL entry + GPT-only flash |
| Kernel panic after replacement | Bad initrd, missing watchdog disable, wrong OSTree path | Check serial log, fix, QDL restore, retry |
| Board shows 05c6:9008 instead of 05c6:9135 | XBL platform check failed (Error 65) | Wrong firmware kit variant (Core vs Vision) |
| Serial console shows no output | Baud rate wrong or timing issue | Check `stty -F /dev/ttyACM0 115200`, power cycle |
