# Dovetail + Xenomai Cobalt Integration — RB3 Gen2 Vision Kit

**Date**: 2026-05-20
**Goal**: Build and boot a Dovetail + Xenomai Cobalt kernel on QCOM 6.6.119
**Status**: ✅ Kernel booted with `SMP PREEMPT DOVETAIL`, userspace pending

## Pre-conditions

| Item | Status |
|------|:---:|
| 176 Dovetail patches applied (dovetail-integration branch) | ✅ |
| qcom_scm_trace.h fix (patch 0175) | ✅ |
| pmic_pdcharger_ulog Makefile fix | ✅ |
| Working initramfs + config archived (build-artifacts/) | ✅ |

## Execution Log — Kernel

### Step 1: prepare-kernel.sh ✅

```bash
cd xenomai && ./scripts/prepare-kernel.sh --linux=../qcom --arch=arm64 --verbose
# Output: IRQ pipeline found - bypassing patch. Links installed. Build system ready.
```

### Step 2: Configure kernel ✅

```
CONFIG_IRQ_PIPELINE=y
CONFIG_DOVETAIL=y
CONFIG_XENOMAI=y
CONFIG_QCOM_WDT=n
CONFIG_QCOM_WDT_CORE=n
CONFIG_INITRAMFS_SOURCE=/tmp/initramfs
CONFIG_BLK_DEV_INITRD=y
```

### Step 3: Compile ✅

```bash
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
# → Image 74MB, zero errors, version string: "SMP PREEMPT DOVETAIL"
```

### Step 4: Deploy ✅

QDL restore → push kernel (74MB) + initrd → power cycle → booted to login prompt.

### Step 5: Verify ✅

Kernel version: `#23 SMP PREEMPT DOVETAIL`.
User confirmed `dmesg | grep -iE "pipeline|dovetail|cobalt"` shows IRQ pipeline active.

---

## Execution Log — Userspace

