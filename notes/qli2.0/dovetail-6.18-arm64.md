# Dovetail 6.18 + Xenomai 3.3.3 — arm64 验证

QLI 2.0 目标是 aarch64，L1 只做**交叉编译**，验证 arm64 架构相关代码
（entry/fpsimd/smp/irq_pipeline）在 6.18 + Xenomai 3.3.3 下能否编过。
x86_64 的完整命令流水见 [step0-x86-qemu-runbook.md](step0-x86-qemu-runbook.md)。

## 版本与工作树

| 项 | 值 |
|----|----|
| 内核 | `linux-dovetail-6.18-arm64`（独立 git worktree，HEAD `25788a6f4`，Linux **6.18.65**） |
| 主树 | `linux-dovetail-6.18`（x86_64 构建，保持不动） |
| Xenomai | `xenomai/`（`stable/v3.3.x`，3.3.3）——两树共享，`__trace_puts` 修复自动生效 |
| 工具链 | `aarch64-linux-gnu-gcc 13.3.0`，`ARCH=arm64` |
| 执行日期 | 2026-12-05 |

## L1 步骤

```bash
git -C linux-dovetail-6.18 worktree add ../linux-dovetail-6.18-arm64 HEAD
bash xenomai/scripts/prepare-kernel.sh \
  --linux=$PWD/linux-dovetail-6.18-arm64 --arch=arm64 --verbose

cd linux-dovetail-6.18-arm64
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j12 Image
```

## 结果 ✅（2026-12-05）

| 检查项 | 结果 |
|--------|------|
| 编译错误 | **0**（`grep -c "error:"` = 0；无需新增适配补丁） |
| 产物 | `arch/arm64/boot/Image`，48 MB |
| 文件类型 | `Linux kernel ARM64 boot executable Image, little-endian, 4K pages` |
| 内核版本 | `6.18.65-g25788a6f480e-dirty` |
| Cobalt/Xenomai 符号 | 359 个（`cobalt_*`、`CoBaLt_*`） |
| 修复验证 | `CoBaLt_ftrace_puts` 已链接进 vmlinux |
| pipeline/dovetail 符号 | `arch_irq_pipeline_init`、`dovetail_init_altsched`、`dovetail_leave_inband` 等存在 |

配置确认：

```
CONFIG_IRQ_PIPELINE=y
CONFIG_DOVETAIL=y
CONFIG_XENOMAI=y
CONFIG_SMP=y
CONFIG_ARM64_VA_BITS=52        # 6.18 defconfig 默认
```

## 结论

- arm64 的 Dovetail 6.18 + Xenomai 3.3.3 **一次编译通过**，没有出现 x86 之外的 API 漂移；
- 已知适配只有 x86 阶段发现的 `__trace_puts`（两树共享同一份 Xenomai 源码）；
- 编译阶段没有暴露新的工作量，L1 成本符合预算。

## L2 结果 ✅（2026-12-06）

### 环境

| 项 | 值 |
|----|----|
| QEMU | 8.2.2 1:8.2.2+ds-0ubuntu1.16（从官方 .deb 解压到 `/tmp/qemu-arm-1.16/`） |
| 机器 | `-M virt -cpu cortex-a57 -smp 2 -m 1G`（TCG，无 KVM） |
| initramfs | 自建静态 init，`notes/qli2.0/l2/init.c`，276 KB |
| 内核 | 现成的 `arch/arm64/boot/Image`（L1 产物，`VA_BITS=52` 配置） |

**踩到的环境坑**：宿主 `/usr/bin/qemu-system-aarch64` 是手工放的旧 binary（1.5），
系统模块目录是 1.16，启动即 `module_load_dso` 断言 abort。绕过方式（无需 sudo）：

```bash
curl -fL -o /tmp/qemu-deb/qemu-system-arm_1.16.deb \
  http://archive.ubuntu.com/ubuntu/pool/main/q/qemu/qemu-system-arm_8.2.2%2bds-0ubuntu1.16_amd64.deb
dpkg-deb -x /tmp/qemu-deb/qemu-system-arm_1.16.deb /tmp/qemu-arm-1.16
```

`CONFIG_ARM64_VA_BITS=52` 在 cortex-a57 上**直接启动成功**（Kconfig 说明无硬件
支持时回退 48 位），GIC 为 GICv2m，无需改配置重编。

### 启动命令

```bash
/tmp/qemu-arm-1.16/usr/bin/qemu-system-aarch64 \
  -M virt -cpu cortex-a57 -smp 2 -m 1G \
  -kernel linux-dovetail-6.18-arm64/arch/arm64/boot/Image \
  -initrd /tmp/initramfs-arm64.cpio.gz \
  -append "console=ttyAMA0" -nographic -no-reboot
```

### 验证输出

```
=== L2: Dovetail 6.18 + Xenomai 3.3.3 on arm64 QEMU ===
[ OK ] uname                  6.18.65-g25788a6f480e-dirty
[ OK ] xenomai version        3.3.3
[ OK ] online cpus            0-1
[ OK ] arch_timer IRQs        total = 823
[ OK ] proxy tick             2 CPU(s) registered
[ OK ] pipeline enabled       announced
[ OK ] pipeline stage         announced
[ OK ] Cobalt banner          present
[ OK ] timer wakeups          5 x 1s sleep took 5.01s

L2 PASS
[    7.098438] reboot: Power down
```

| 检查项 | 结果 |
|--------|------|
| 启动 | 正常，7 秒内完成检查并 poweroff |
| SMP | 2 核 online |
| arch_timer PPI | 823 次中断（1.8 的 bug 是 0，此处正常） |
| proxy tick | CPU0/CPU1 各注册一个（62.50MHz） |
| timer | 5 × 1s 睡眠共 5.01s |
| Cobalt | v3.3.3，pipeline stage 正常 |

> 测试脚本自身的一个 bug 已修正：`irq_sum_for()` 用 `(unsigned long long)-1`
> 作"未找到"哨兵，而无符号比较使 `-1 > 0` 为真，导致 "not found" 被误判为 OK。
> 现改为显式 found 标志；proxy tick 是 synthetic IRQ，不在 `/proc/interrupts`，
> 改从 `/dev/kmsg` 的 "proxy tick device registered" 计数验证。

## 结论

- 上游 **6.18.65 + Dovetail + Xenomai 3.3.3 在 arm64** 上编译、SMP 启动、
  timer/proxy tick、Cobalt 初始化全部正常；
- L2 没有暴露新的适配问题；
- QCOM GIC 的 `enforce_irqctx` 行为不在上游树中，需在 QCOM 6.18.30 阶段验证。

## 后续

- QCOM 6.18.30 冲突探针（`git am --3way`）
- 可选 L3：交叉编译 Xenomai 用户态库，跑真正的 Cobalt latency（1.8 未做）
