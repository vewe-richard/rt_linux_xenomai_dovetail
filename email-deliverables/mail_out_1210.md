Subject: Re: 回复：qli 2.0 migration — QLI 2.0 image builds and QEMU validation

Hi William,

A brief follow-up with a concrete milestone.

Since my last note, the QLI 2.0 work has moved from "kernel builds" to
"image builds and boots":

- Full Yocto image (`qcom-minimal-image`) builds successfully on QLI 2.0.
- The image boots in QEMU: Linux 6.18.30 DOVETAIL, IRQ pipeline active,
  Cobalt 3.3.3.
- Xenomai userspace is present and working: `/proc/xenomai/version` = 3.3.3,
  and `latency` runs with 0 overruns.
- I added a repeatable QEMU validation script and fixed the GCC 15 / QA
  issues found in the QLI 2.0 toolchain.

Attached is the v0.2 snapshot (commit 30b56e4), which supersedes v0.1.

Board validation on the production hardware is the remaining technical step.
When you have a moment, could you share the SoC/board model of the hardware
you're shipping? That will let me prepare the matching machine configuration
and DTB.

Best regards,
Jiang
