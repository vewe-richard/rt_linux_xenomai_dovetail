# RB3 Gen2 Build Artifacts

Working initramfs and kernel config for booting the QCOM QLI 1.8 (kernel 6.6.119)
Dovetail + Xenomai Cobalt kernel on RB3 Gen2 Vision Kit.

## Files

- `init` — initramfs init script (OSTree-aware, finds deployment, switch_root)
- `busybox-arm64` — statically linked busybox v1.36.1 for aarch64
- `kernel-config` — working kernel .config from original QLI 1.8 board kernel
- `initrd.img.gz` — pre-built initrd CPIO gzip archive (~1.2MB)

## Rebuild initrd

```bash
mkdir -p /tmp/initramfs/{bin,dev,proc,sys,etc,tmp}
cp busybox-arm64 /tmp/initramfs/bin/busybox
cd /tmp/initramfs/bin
for cmd in sh ls cat mount cp echo sleep mknod mdev grep dmesg reboot mkdir seq head; do
  ln -sf busybox $cmd
done
ln -sf busybox cttyhack
ln -sf busybox switch_root
cp ../init /tmp/initramfs/init
chmod +x /tmp/initramfs/init
cd /tmp/initramfs && find . | cpio -o -H newc | gzip > initrd.img.gz
```

## Kernel Config Notes

- `CONFIG_QCOM_WDT=n` and `CONFIG_QCOM_WDT_CORE=n` MUST be disabled
- `CONFIG_BLK_DEV_INITRD=y` MUST be enabled
- `CONFIG_INITRAMFS_SOURCE` should point to initramfs directory
