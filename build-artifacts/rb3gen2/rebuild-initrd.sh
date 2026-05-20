#!/bin/bash
# Rebuild initrd from persistent initramfs source
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$SCRIPT_DIR/initramfs"
OUT="$SCRIPT_DIR/initrd.img.gz"

# Ensure busybox and symlinks
cd "$SRC/bin"
for cmd in sh ls cat mount cp echo sleep mknod mdev grep dmesg reboot mkdir seq head; do
  ln -sf busybox $cmd 2>/dev/null
done
ln -sf busybox cttyhack 2>/dev/null
ln -sf busybox switch_root 2>/dev/null

cd "$SRC"
find . | cpio -o -H newc 2>/dev/null | gzip > "$OUT"
echo "Initrd built: $(ls -lh "$OUT" | awk '{print $5}')"
