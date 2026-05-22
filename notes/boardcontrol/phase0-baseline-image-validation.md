# Phase 0: Build & Validate Baseline Yocto Image on RB3 Gen2

**Date**: 2026-05-22
**Goal**: Build QLI 1.8 `qcom-minimal-image` on rb3dev and flash to RB3 Gen2 Vision Kit, confirming normal boot.
**Status**: ✅ Completed — 2026-05-22

## Context (for the AI executing this)

This document is a self-contained guide for building and validating the QCOM QLI 1.8
Yocto image on the rb3dev server. The build will be used as a baseline — later we apply
a Dovetail + Xenomai Cobalt Yocto layer and compare.

**Target board**: RB3 Gen2 Vision Kit (QCS6490), currently online at rb3dev.
**Build machine**: rb3dev (the same server connected to the board).
**Disk budget**: ~80 GB available. Every GB matters.

## Step 1: Create Workspace Directory

```bash
mkdir -p ~/xenomai-test && cd ~/xenomai-test
```

## Step 2: Install Proxy (if needed)

If rb3dev needs a proxy for internet access, set it up now. Check if the proxy
script exists:
```bash
ls ~/work/2026/xenomai/qcom-build/proxy.sh 2>/dev/null
```
If exists, `source ~/work/2026/xenomai/qcom-build/proxy.sh` later when building.

## Step 3: repo init (shallow clone to save disk)

```bash
repo init --depth=1 \
  -u https://github.com/qualcomm-linux/qcom-manifest \
  -b qcom-linux-scarthgap \
  -m qcom-6.6.119-QLI.1.8-Ver.1.1.xml
```

## Step 4: repo sync

```bash
repo sync -c -j8
```

## Step 5: Clone meta-qcom-realtime Reference Layer

```bash
git clone https://github.com/qualcomm-linux/meta-qcom-realtime \
  -b qcom-6.6.119-QLI.1.8-Ver.1.1_realtime-linux-1.1 \
  layers/meta-qcom-realtime
```

> Detached HEAD is normal and expected.

## Step 6: Remove .repo/ to Free Disk

After repo sync completes, the `.repo/` directory (git metadata for all layers)
is no longer needed by bitbake. Delete it:

```bash
rm -rf .repo/
```

This frees ~2-3 GB with shallow clone (would be ~30 GB without `--depth=1`).

## Step 7: Configure Build Environment

```bash
cd ~/xenomai-test

# Set proxy if needed:
# source /path/to/proxy.sh

export EXTRALAYERS="meta-qcom-realtime"
MACHINE=qcs6490-rb3gen2-vision-kit \
  DISTRO=qcom-wayland \
  source setup-environment
```

Expected output:
```
Your build environment has been configured with:
    MACHINE    = qcs6490-rb3gen2-vision-kit
    DISTRO     = qcom-wayland
```

## Step 8: Build

```bash
bitbake qcom-minimal-image
```

> `qcom-minimal-image` is used (not `qcom-multimedia-image`) because the latter
> requires Qualcomm account authentication for proprietary prebuilts from
> `softwarecenter.qualcomm.com`.

**Build time**: 2-10 hours depending on CPU and sstate cache availability.
Without sstate-cache, expect the longer end.

## Step 9: Monitor Disk Space

If the build fails with "No space left on device":
```bash
# Check disk usage
df -h ~

# Clean partial build artifacts
rm -rf build-qcom-wayland/tmp-glibc/work/*/*/temp

# If still failing, clean the entire work directory:
# rm -rf build-qcom-wayland/tmp-glibc/work/
```

## Step 10: Verify Build Output

```bash
ls build-qcom-wayland/tmp-glibc/deploy/images/qcs6490-rb3gen2-vision-kit/qcom-minimal-image/
```

Expected files:
```
prog_firehose_ddr.elf    ← Firehose programmer
rawprogram0.xml..5.xml   ← Partition flash programs
patch0.xml..5.xml        ← Patch files
efi.bin                  ← ESP partition (~43 MB)
system.img               ← Rootfs (~635 MB)
dtb.bin                  ← Device tree
gpt_main*.bin            ← GPT partition tables
gpt_backup*.bin
aop.mbn, tz.mbn, ...     ← Qualcomm firmware
```

Total directory size: ~1.3 GB.

## Step 11: Free Disk After Build

Once build completes successfully, delete the working directory to free space:

```bash
# This frees ~30-40 GB (intermediate build objects, no longer needed for flashing)
rm -rf build-qcom-wayland/tmp-glibc/work/
```

Keep only the deploy directory with the final images.

## Step 12: QDL Flash to RB3 Gen2

The board is connected to rb3dev via USB and relay power control.

### 12a: Enter EDL Mode

```bash
# Press F_DL, power cycle
curl -s "http://10.0.198.20/relay/0?turn=on"
sleep 2
curl -s "http://10.0.198.19/relay/1?turn=off"
sleep 8
curl -s "http://10.0.198.19/relay/1?turn=on"
sleep 20
curl -s "http://10.0.198.20/relay/0?turn=off"

# Verify EDL mode
lsusb | grep "05c6:9008"
```

### 12b: First QDL Run (ESP + System)

```bash
cd ~/xenomai-test/build-qcom-wayland/tmp-glibc/deploy/images/qcs6490-rb3gen2-vision-kit/qcom-minimal-image

sudo qdl prog_firehose_ddr.elf rawprogram0.xml patch0.xml
```

> The firehose programmer has an internal timeout (~45-60s). Some partitions
> (like GPT tables on LUN 0) may be skipped. This is expected.

### 12c: Second QDL Run (GPT Tables)

Re-enter EDL mode (same as Step 12a), then:

```bash
sudo qdl prog_firehose_ddr.elf \
  rawprogram0-gpt.xml patch0.xml \
  rawprogram3.xml patch3.xml \
  rawprogram5.xml patch5.xml
```

> If `rawprogram0-gpt.xml` does not exist in the image directory, create it:
> ```xml
> <?xml version="1.0" ?>
> <data>
>   <program start_sector="0" size_in_KB="24.0"
>     physical_partition_number="0" partofsingleimage="true"
>     file_sector_offset="0" num_partition_sectors="6"
>     readbackverify="false" filename="gpt_main0.bin" sparse="false"
>     start_byte_hex="0x0" SECTOR_SIZE_IN_BYTES="4096" label="PrimaryGPT"/>
>   <program start_sector="NUM_DISK_SECTORS-5." size_in_KB="20.0"
>     physical_partition_number="0" partofsingleimage="true"
>     file_sector_offset="0" num_partition_sectors="5"
>     readbackverify="false" filename="gpt_backup0.bin" sparse="false"
>     start_byte_hex="(4096*NUM_DISK_SECTORS)-20480." SECTOR_SIZE_IN_BYTES="4096"
>     label="BackupGPT"/>
> </data>
> ```

### 12d: Wait for Boot

```bash
# After ~30s, check USB gadget appears
lsusb | grep "05c6:9135"

# Check ADB
adb devices
```

## Step 13: Verify Boot

### Via Serial Console:
```bash
sudo screen /dev/ttyACM0 115200
# Exit: Ctrl+A, k, y
```

Expected:
```
Qualcomm Linux 1.8-ver.1.1 qcs6490-rb3gen2-vision-kit ttyMSM0
qcs6490-rb3gen2-vision-kit login:
```

Login: `root` (no password).

### Verify:
```bash
# Kernel version should show PREEMPT_RT
uname -r
# Expected: 6.6.119-rt67-...-dirty

# ADB should work
adb shell "echo ok"
```

## Success Criteria

- [ ] Board boots to login prompt on serial console
- [ ] `uname -r` shows `6.6.119-rt67-...`
- [ ] ADB shell works
- [ ] No kernel panic or boot loop

## If Boot Fails

1. Check serial console for panic reason
2. Recover by QDL-flashing the vendor image (known-good at `/home/rb3/jiang/target/`)
3. Check if `rawprogram0-gpt.xml` was created correctly
4. Verify all firmware files were present in the image directory

## Post Phase 0

After successful validation:
- The `qcom-minimal-image/` directory on rb3dev serves as the baseline
- Proceed to Phase 1: create `meta-qcom-xenomai` layer
- Phase 2: repeat this process with the Xenomai image, compare results

---

## Execution Results (2026-05-22)

### Build

| Item | Value |
|------|-------|
| Workspace | `~/xenomai-test/` |
| Disk used | 93 GB / 116 GB |
| Build time | ~2 hours (second build with sstate cache) |
| Image | `qcom-minimal-image` |
| Output | 53 files, ~2 GB total |
| system.img | 1.4 GB |
| efi.bin | 512 MB |
| Kernel | 6.6.119-rt67 (PREEMPT_RT) |

### Build Fixes Applied

1. **AppArmor**: `sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`
2. **LVM extend**: From 107GB to 116GB (disabled sda2 swap, extended LV)
3. **lz4**: `sudo apt-get install lz4`

### QDL Flash

All partitions flashed in 2 QDL runs (no firehose timeout — system.img only 1.4GB):

```
Run 1: rawprogram0 → efi + system + GPT (LUN 0) — all succeeded
Run 2: rawprogram1-5 → firmware + GPT (LUN 1-5) — all succeeded
```

### Board Verification

| Check | Result |
|-------|--------|
| Boot to login | ✅ |
| `uname -r` | `6.6.119-rt67-qli-1.8-ver.1.1-...-dirty` |
| Rootfs marker | ✅ `/etc/jiangjqian-marker.txt` |
| Kernel marker | ✅ `dmesg \| grep jiangjqian-test-kernel` |
| Password | `root` / `oelinux123` |

### meta-qcom-test Layer

Created as learning exercise at `~/xenomai-test/layers/meta-qcom-test/`:

```
meta-qcom-test/
├── conf/layer.conf
├── recipes-kernel/linux/
│   ├── linux-qcom-custom-rt_6.6.bbappend    # SRC_URI:append patch
│   └── linux-qcom-custom-rt/
│       └── 0001-init-add-custom-marker.patch  # kernel patch
├── recipes-qcom/images/
│   └── qcom-minimal-image.bbappend           # IMAGE_INSTALL:append
└── recipes-test/custom-marker/
    ├── custom-marker_1.0.bb                  # simple recipe
    └── files/marker.txt                      # installed to /etc/
```

Key learning: `SRC_URI:append = " file://..."` needs leading space
when base recipe's SRC_URI ends without whitespace.

### Disk Cleanup

After build, `rm -rf build-qcom-wayland/tmp-glibc/work/` frees ~30 GB.
Source downloads in `downloads/` (15 GB) can also be removed if not rebuilding.
