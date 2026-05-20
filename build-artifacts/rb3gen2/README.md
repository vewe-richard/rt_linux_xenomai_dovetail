# RB3 Gen2 Build Artifacts

Working initramfs and kernel config for booting the QCOM QLI 1.8 (kernel 6.6.119)
Dovetail + Xenomai Cobalt kernel on RB3 Gen2 Vision Kit.

## Files

| File | Description |
|------|-------------|
| `initramfs/` | Initramfs source tree (persistent, survives reboots) |
| `initramfs/init` | OSTree-aware init script (switch_root) |
| `initramfs/bin/busybox` | Static busybox v1.36.1 for aarch64 |
| `initramfs/lib/firmware/` | QCOM firmware files (qupv3fw.elf) |
| `initrd.img.gz` | Pre-built initrd CPIO gzip archive |
| `kernel-config` | Working kernel .config from original QLI 1.8 board kernel |
| `rebuild-initrd.sh` | Script to rebuild initrd from initramfs/ source |

## Rebuild initrd

```bash
./rebuild-initrd.sh
# → initrd.img.gz
```

## Kernel config

```bash
cd ../../qcom
cp ../build-artifacts/rb3gen2/kernel-config .config

# Required options
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
./scripts/config --disable CONFIG_QCOM_WDT
./scripts/config --disable CONFIG_QCOM_WDT_CORE
./scripts/config --set-str CONFIG_INITRAMFS_SOURCE $(pwd)/../build-artifacts/rb3gen2/initramfs
./scripts/config --enable CONFIG_BLK_DEV_INITRD
make ARCH=arm64 olddefconfig
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
```

## Notes

- `CONFIG_QCOM_WDT=n` and `CONFIG_QCOM_WDT_CORE=n` MUST be disabled
- `CONFIG_BLK_DEV_INITRD=y` MUST be enabled
- Run `prepare-kernel.sh` first if Xenomai sources are not yet linked
