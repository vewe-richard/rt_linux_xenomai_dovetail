# Dovetail + Xenomai Cobalt Patches for QCOM 6.6.119 (2026-05-21)

## Baseline

| Item | Value |
|------|-------|
| Base repo | `git.codelinaro.org/clo/la/kernel/qcom` |
| Base tag | `kernel.qclinux.1.0.r1-rel` |
| Base commit | QCOM QLI 1.0 — Linux 6.6.119 |

## Patch Breakdown

| Range | Count | Source |
|-------|-------|--------|
| 0001–0171 | 171 | Dovetail v6.6.y-dovetail (linux-dovetail) |
| 0172 | 1 | x86_64 build fix |
| 0173 | 1 | QCOM BSP drm_of.h syntax fix |
| 0174–0175 | 2 | Xenomai Cobalt integration |
| 0176 | 1 | IRQ deferred replay fix for QCOM GIC |
| 0177 | 1 | drivers/soc/qcom/Makefile CFLAGS fix + kernel config |
| 0178 | 1 | Replace Xenomai symlinks with real files (standalone) |

## Key Change from 0517

Patches 0174-0175 originally created symlinks into the Xenomai source tree
(via prepare-kernel.sh). Patch 0178 replaces all symlinks with actual file
copies, making the series fully standalone — no Xenomai source tree or
prepare-kernel.sh needed.

## How to Apply

```bash
cd <qcom-kernel-tree>
git checkout -b dovetail
for p in patches-deliverable/0521/*.patch; do
  git am --3way "$p" || break
done
```

## Verified

| Platform | Status |
|----------|--------|
| ARM64 cross-compile | ✅ |
| RB3 Gen2 Vision Kit (QCS6490) | ✅ ~20 µs latency |
