# QLI 2.0 真实 BSP 配置重编与 QEMU 验证

> 日期：2026-12-06
>
> 目的：把冲突探针用的纯 `defconfig` 换成 **QLI 2.0 真实 BSP 配置**，
> 重编内核并验证运行时行为。这是上板前必须做的一步。

## 配置来源（全部锁定 revision）

| 来源 | revision / 文件 |
|------|-----------------|
| manifest | `qli-2.0.xml`，分支 `qcom-linux-wrynose` |
| `meta-qcom` | `ef0004df267743cc89d6a09bc724bc99ff541c01` |
| `meta-qcom-distro` | `775dc8c710f382ef8183000e7f0d40bc7dcf61cc` |
| kernel | `5086fd78...`（已在 `qcom-6.18/`） |
| kernel provider | `qcom-base.inc`: `PREFERRED_PROVIDER_virtual/kernel ?= "linux-qcom"` |

`bsp-additions.cfg` 取自：

```
https://raw.githubusercontent.com/qualcomm-linux/meta-qcom/ef0004df2677.../recipes-kernel/linux/linux-qcom-6.18/configs/bsp-additions.cfg
```

## 配置拼装顺序

来自 `linux-qcom_6.18.bb` 的 `do_configure:prepend`：

1. `arch/arm64/configs/defconfig`（内核树内）
2. `arch/arm64/configs/prune.config`
3. `arch/arm64/configs/qcom.config`
4. `bsp-additions.cfg`（meta-qcom recipe）
5. `qcom_debug.config`（仅 `DEBUG_BUILD=1`，本次未用）
6. 再叠加 `dovetail.cfg` + `xenomai.cfg`（沿用 1.8 层）

实际命令：

```bash
cd qcom-6.18
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
scripts/kconfig/merge_config.sh -m -O . .config \
  arch/arm64/configs/prune.config \
  arch/arm64/configs/qcom.config \
  /tmp/qli2.0-bsp/bsp-additions.cfg \
  /tmp/qli2.0-bsp/dovetail.cfg \
  /tmp/qli2.0-bsp/xenomai.cfg
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
```

## 配置校验

| 检查项 | 结果 |
|--------|------|
| `CONFIG_IRQ_PIPELINE` | `=y` |
| `CONFIG_DOVETAIL` | `=y` |
| `CONFIG_XENOMAI` | `=y` |
| `CONFIG_PROVE_LOCKING` | `is not set` |
| `CONFIG_LOCKDEP` | 未启用 |
| `CONFIG_NO_HZ_FULL` | `=y` |
| `CONFIG_HZ_1000` | `=y` |
| `CONFIG_PREEMPT` | `=y` |
| BSP 选项 | UFS/NVMe/DMABUF 等已生效 |
| 与探针 defconfig 的差异 | **2252 项** |

已知偏差：`CONFIG_MIGRATION=y`。`xenomai.cfg` 里写的是 `=n`，但被内核
`select MIGRATION`（`mm/Kconfig`）强制启用。1.8 也存在同样情况，不影响启动，
但会略微增加延迟，后续可评估是否关闭触发它的选项。

## 编译结果

```bash
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j12 Image modules
```

| 项 | 值 |
|----|-----|
| 编译错误 | **0** |
| 内核版本 | `6.18.30-g7a68c4e08575-dirty` |
| Image | **33 MB**（大量驱动为模块，故比探针版 49 MB 小） |
| 模块 | **1132 个 `.ko`** |

## QEMU 启动验证 ✅

```bash
/tmp/qemu-arm-1.16/usr/bin/qemu-system-aarch64 \
  -M virt -cpu cortex-a57 -smp 2 -m 1G \
  -kernel qcom-6.18/arch/arm64/boot/Image \
  -initrd /tmp/initramfs-arm64.cpio.gz \
  -append "console=ttyAMA0" -nographic -no-reboot
```

```
=== L2: Dovetail 6.18 + Xenomai 3.3.3 on arm64 QEMU ===
[ OK ] uname                  6.18.30-g7a68c4e08575-dirty
[ OK ] xenomai version        3.3.3
[ OK ] online cpus            0-1
[ OK ] arch_timer IRQs        total = 2460
[ OK ] proxy tick             2 CPU(s) registered
[ OK ] pipeline enabled       announced
[ OK ] pipeline stage         announced
[ OK ] Cobalt banner          present
[ OK ] timer wakeups          5 x 1s sleep took 5.02s

L2 PASS
```

- 无 `BUG`/`WARNING`/`Oops`；
- 相比探针配置，`arch_timer` 中断数更高（2460 vs 778），说明 BSP 配置下
  timer/tick 行为不同，但 pipeline 和 Cobalt 均正常；
- 1.8 的 GIC deferred replay 问题在 BSP 配置下同样未复发。

## 局限

- initramfs 没有加载任何 `.ko` 模块，验证的是 built-in 部分；
- QEMU 的 GIC 是模拟的，板级驱动（pinctrl-msm、spmi-pmic-arb、rpmh 等）
  未实际运行；
- 这是手工复刻的 BSP 配置，最终仍应以 Yocto `bitbake -c configure linux-qcom`
  生成的 `.config` 为准。

## 下一步

- Yocto wrynose 层移植（recipe 基于 `linux-qcom_6.18.bb`）；
- 用 Yocto 构建完整镜像/UKI，与手工配置结果对比；
- 板级验证（RB3 core-kit 近似，或客户生产硬件）。
