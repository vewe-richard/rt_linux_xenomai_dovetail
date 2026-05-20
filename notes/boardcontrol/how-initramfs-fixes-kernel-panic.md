# How Initramfs Fixes the Kernel Panic on RB3 Gen2 Vision Kit

**Date**: 2026-05-20
**Context**: Booting a compiled kernel from the QCLINUX 1.0 clean tree on a board running QLI 1.8 prebuilt images.

## The Problem

The QLI 1.8 prebuilt kernel has uncommitted patches (version string ends with `-dirty`)
that our clean `./qcom` tree lacks. Without these patches, the kernel cannot mount
the root filesystem and panics:

```
VFS: Unable to mount root fs on unknown-block(0,0)
```

## Root Cause

Two independent issues cascade:

### Issue 1: UFS driver is async, device not ready at mount time

The UFS driver probes asynchronously. When the kernel tries `root=LABEL=otaroot`,
the UFS controller hasn't finished initializing → `unknown-block(0,0)`.

`rootwait` does NOT fix this — the driver probe chain for QCOM UFS depends on
firmware files (e.g., `qupv3fw.elf`) that are only loaded during late driver binding.

### Issue 2: The root partition is an OSTree repository, not a traditional rootfs

Even if the kernel mounts `/dev/sda3` directly (bypassing the LABEL lookup), it fails
with `No working init found`:

```
/dev/sda3 content:
  boot/
  lost+found/
  ostree/               ← NOT a rootfs!

Actual rootfs is at:
  /dev/sda3/ostree/deploy/poky/deploy/<hash>.0/
    sbin/init -> ../lib/systemd/systemd
    bin/  boot/  etc/  lib/  usr/  var/
```

The QLI 1.8 `-dirty` patches teach the kernel to read the `ostree=` boot parameter
and automatically locate the deployment subdirectory. Our clean kernel doesn't have this.

## The Fix: Initramfs with OSTree Awareness

An initramfs runs **before** the kernel attempts to mount the root filesystem.
We replaced the missing kernel logic with a 20-line shell script:

```sh
#!/bin/sh
mount -t proc none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev

# Wait for UFS (async probe)
for i in $(seq 1 30); do
  [ -b /dev/sda3 ] && break
  sleep 1
done

# Mount the OSTree repository partition
mkdir -p /newroot
mount -t ext4 /dev/sda3 /newroot

# Discover the actual deployment root
OSTREE_DEPLOY=$(ls -d /newroot/ostree/deploy/poky/deploy/*.0 | head -1)

# Bind-mount it as the real root and switch
mkdir -p /realroot
mount --bind "$OSTREE_DEPLOY" /realroot
mount -t proc none /realroot/proc
mount -t sysfs none /realroot/sys
mount -o bind /dev /realroot/dev

exec switch_root /realroot /sbin/init
```

## Why This Works

```
Without initramfs (panic path):
  Kernel boots → try mount_root() immediately → UFS not ready → panic
                                                         OR
                  UFS ready → mount /dev/sda3 → no /sbin/init found → panic

With initramfs (working path):
  Kernel boots → unpack initramfs → run /init
    → wait for UFS (30s max)
    → mount partition
    → find OSTree deployment
    → bind-mount to /realroot
    → switch_root to systemd
```

The initramfs handles what the QLI 1.8 `-dirty` patches do: OSTree deployment discovery.
The 30-second UFS wait handles what the async probe delay requires.

## Required Configuration

```
CONFIG_BLK_DEV_INITRD=y       # Load external initramfs from bootloader
CONFIG_INITRAMFS_SOURCE=...   # Embed identical initramfs as fallback
CONFIG_QCOM_WDT=n             # Disable watchdog (11s bark timer)
CONFIG_QCOM_WDT_CORE=n
```

## Verification

Successful boot log excerpt:

```
=== initramfs ready ===
Kernel: Linux version 6.6.119-qli-1.8-ver.1.1-16547-g380a343250d3-dirty
Found /dev/sda3 after 1s
OSTree deployment: /newroot/ostree/deploy/poky/deploy/0140a288...0
Switching root to OSTree deployment...
[  OK  ] Finished OSTree Remount OS/ Bind Mounts.
[  OK  ] Started Android Debug Bridge
Qualcomm Linux 1.8-ver.1.1 qcs6490-rb3gen2-vision-kit ttyMSM0
qcs6490-rb3gen2-vision-kit login:
```

## Related Documents

- [qcom-kernel-build-and-deploy.md](qcom-kernel-build-and-deploy.md) — full build & deploy procedure
- [qdl-recovery-and-kernel-test.md](qdl-recovery-and-kernel-test.md) — QDL recovery & kernel replacement
- [flash-qli1.4.md](flash-qli1.4.md) — QLI flashing experience & QDL workflow details
