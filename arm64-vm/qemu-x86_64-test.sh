#!/bin/bash
# Launch QEMU x86_64 with Dovetail + Xenomai kernel, drop to interactive shell
# Kernel: QCOM 6.6.119 + Dovetail + Xenomai Cobalt (x86_64 build)
#
# Dependencies (not in git):
#   Kernel bzImage: ../qcom/arch/x86/boot/bzImage
#   Initramfs:      /tmp/x86_64-initramfs.cpio.gz

set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

exec qemu-system-x86_64 -enable-kvm -cpu host -smp 2 -m 1G \
  -kernel "$PROJECT_DIR/qcom/arch/x86/boot/bzImage" \
  -initrd /tmp/x86_64-initramfs.cpio.gz \
  -append "console=ttyS0" -nographic -no-reboot
