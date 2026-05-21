# Standalone Dovetail + Xenomai Cobalt Patch for QCOM 6.6.119

**Date**: 2026-05-21
**Result**: ✅ Customer-ready single patch. Delivered to Jonathan for custom hardware testing.
**Latency**: ~20 µs on RB3 Gen2 Vision Kit

## What It Is

A single `patch -p1` file that adds Dovetail IRQ pipeline + Xenomai Cobalt kernel support
to the downstream Qualcomm kernel 6.6.119 (QCLINUX 1.0). No `prepare-kernel.sh` needed.
No Xenomai source tree needed. All Xenomai Cobalt kernel files are real files, not symlinks.

## How It Was Created

### Source

- 176 patches from `patches-deliverable/0517/` (Dovetail v6.6.y + QCOM fixes + Xenomai Cobalt)
- Xenomai Cobalt kernel source from `xenomai/` (stable/v3.3.x)

### Steps

```bash
cd qcom

# 1. Start from QCOM baseline
git checkout kernel.qclinux.1.0.r1-rel
git checkout -b dovetail-standalone-patch

# 2. Apply all 176 Dovetail + Xenomai patches
for p in /home/rb3/work/2026/xenomai/patches-deliverable/0517/*.patch; do
  git am --3way "$p" || break
done

# 3. Run prepare-kernel.sh to create Xenomai Cobalt symlinks
cd /home/rb3/work/2026/xenomai/xenomai
./scripts/prepare-kernel.sh --linux=/home/rb3/work/2026/xenomai/qcom --arch=arm64

# 4. Replace ALL symlinks with real file copies
cd /home/rb3/work/2026/xenomai/qcom
find kernel/xenomai/ drivers/xenomai/ include/xenomai/ \
  arch/arm64/xenomai/ arch/x86/xenomai/ \
  include/asm-generic/xenomai/ include/trace/events/cobalt-*.h \
  -type l | while read sl; do
  target=$(readlink "$sl")
  [ -f "$target" ] && { rm "$sl"; cp "$target" "$sl"; }
done
# Verify: find kernel/xenomai/ -type l → 0

# 5. Commit and generate combined diff
git add -A
git commit -m "Replace Xenomai symlinks with real files"
git diff kernel.qclinux.1.0.r1-rel..HEAD > dovetail-xenomai-combined.patch
```

> **Critical**: Must use `patch -p1` not `git apply` to apply the patch.
> `git apply` fails silently with combined diffs containing symlink-to-file typechanges.

### Patch Contents

| Component | Patches |
|-----------|---------|
| Raw console / printk | 0001-0007 |
| Thread-local sync flags | 0008-0010 |
| Eventfd / clocksource / vDSO | 0011-0020 |
| IRQ pipeline core | (distributed) |
| Dovetail core (kernel/dovetail.c, etc.) | (distributed) |
| ARM64 architecture adaptation | (distributed) |
| Xenomai Cobalt kernel integration | 0174-0175 |
| QCOM build fixes | 0172-0173 |
| IRQ deferred replay fix | 0176 |

Total: 176 patches, ~1033 files, +260K lines

## How to Test

### Step 1: Prepare clean baseline

```bash
cd qcom
git checkout -f kernel.qclinux.1.0.r1-rel
git checkout -b test-standalone
```

### Step 2: Apply the patch

```bash
patch -p1 < /home/rb3/work/2026/xenomai/build-artifacts/dovetail-xenomai-combined.patch
```

### Step 3: Verify

```bash
# No symlinks
find kernel/xenomai/ drivers/xenomai/ include/xenomai/ arch/arm64/xenomai/ -type l | wc -l
# Expected: 0

# Real files exist
file kernel/xenomai/init.c kernel/dovetail.c include/linux/dovetail.h
# Expected: C source / ASCII text
```

### Step 4: Build

```bash
make ARCH=arm64 qcom_defconfig
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
make ARCH=arm64 olddefconfig
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
```

### Step 5: Check kernel

```bash
strings arch/arm64/boot/Image | grep "Linux version"
# Should show: DOVETAIL
```

### Step 6: Deploy to board and test latency

```bash
# Push kernel + initrd to ESP
adb push arch/arm64/boot/Image /var/volatile/new-image
adb push /home/rb3/work/2026/xenomai/build-artifacts/rb3gen2/initrd.img.gz /var/volatile/new-initrd

adb shell "
mount /dev/sda1 /mnt
cp /var/volatile/new-image /mnt/ostree/poky-71d571264472a28e4d246c1bc728aad56fc143f40eb1b8257d233f728024c358/vmlinuz-6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty
cp /var/volatile/new-initrd /mnt/ostree/poky-71d571264472a28e4d246c1bc728aad56fc143f40eb1b8257d233f728024c358/initramfs-6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty.img
sync && umount /mnt
"

# Reboot and test
adb reboot
# Wait for login, then:
export LD_LIBRARY_PATH=/var/persist/xenomai/lib:$LD_LIBRARY_PATH
/var/persist/xenomai/bin/latency
```

## Customer Delivery

```bash
# Deliver these files:
build-artifacts/dovetail-xenomai-combined.patch    # 8.7MB — kernel patch
build-artifacts/rb3gen2/initrd.img.gz              # 1.2MB — initramfs (OSTree-aware)
build-artifacts/rb3gen2/initramfs/                 # initramfs source tree
build-artifacts/rb3gen2/rebuild-initrd.sh          # initrd rebuild script
```

Customer instructions:
```bash
cd <qcom-kernel-tree>
patch -p1 < dovetail-xenomai-combined.patch
make ARCH=arm64 <their_defconfig>
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
make ARCH=arm64 olddefconfig
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
```

No `prepare-kernel.sh` required. No Xenomai source tree required.
