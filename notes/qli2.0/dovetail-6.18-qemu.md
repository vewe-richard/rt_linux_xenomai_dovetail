# Dovetail v6.18 + Xenomai 3.3.3 — QEMU 验证 (2026-12-05)

QLI 2.0 迁移的前置验证：不碰 QCOM 树，先确认上游 Dovetail 6.18 与 Xenomai 3.3.3
能编译、启动、跑 latency。等价于 1.8 项目的 Step 0。

> 完整命令流水、每步验证方式和正反判据见
> **[step0-x86-qemu-runbook.md](step0-x86-qemu-runbook.md)**（可复现 runbook）。

## 版本

| 项 | 值 |
|----|----|
| linux-dovetail | `v6.18.y-dovetail`，HEAD `25788a6f4`（2026-11-25），Linux **6.18.65** |
| Xenomai | `stable/v3.3.x`，HEAD `849f77a`，**3.3.3** |
| QEMU | x86_64, `-enable-kvm -cpu host -smp 4 -m 4096` |
| rootfs | `/home/richard/work/images/ubuntu/server/image-8G.img`（1.8 Step 0 用过的 Ubuntu 镜像，内含 `/usr/xenomai` 3.3.3） |

## 构建

```bash
git clone --depth=1 --filter=blob:none -b v6.18.y-dovetail \
  https://gitlab.com/Xenomai/linux-dovetail.git linux-dovetail-6.18
git clone --depth=1 -b stable/v3.3.x \
  https://gitlab.com/Xenomai/xenomai3/xenomai.git xenomai

bash xenomai/scripts/prepare-kernel.sh \
  --linux=$PWD/linux-dovetail-6.18 --arch=x86 --verbose

cd linux-dovetail-6.18
make x86_64_defconfig
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
make olddefconfig
make -j12
```

## 6.18 兼容修复（重要，需带入 QLI 2.0 补丁集）

Xenomai 3.3.3 编译失败：

```
kernel/xenomai/posix/syscall.c:202: error: too many arguments to function '__trace_puts'
```

Linux 6.18 把 `__trace_puts(unsigned long ip, const char *str, int size)` 改成了
`__trace_puts(unsigned long ip, const char *str)`（长度由 strlen 决定）。
修复 `xenomai/kernel/cobalt/posix/syscall.c`：

```c
	len = cobalt_strncpy_from_user(buf, str, sizeof(buf) - 1);
	if (len < 0)
		return -EFAULT;
	buf[len] = '\0';

#ifdef CONFIG_TRACING
	__trace_puts(_THIS_IP_, buf);
#endif
```

这是 6.18 内核 API 漂移的第一个点；后续在 QCOM 6.18.30 上编译时预计还会有类似问题。

## QEMU 启动

```bash
qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 4096 \
  -kernel linux-dovetail-6.18/arch/x86/boot/bzImage \
  -append "root=/dev/sda1 rw console=ttyS0" \
  -drive file=/home/richard/work/images/ubuntu/server/image-8G.img,format=raw,snapshot=on \
  -netdev user,id=n0,hostfwd=tcp::10003-:22 \
  -device e1000,netdev=n0,mac=52:54:98:76:00:03 \
  -nographic -no-reboot
```

> 镜像属主是 richard，QEMU 无需 sudo；`snapshot=on` 避免改动原镜像。

## 验证结果 ✅

| 检查项 | 状态 | 值 |
|--------|------|-----|
| 内核版本 | OK | `6.18.65-g25788a6f480e-dirty` |
| IRQ pipeline | OK | `IRQ pipeline enabled` / `high-priority Xenomai stage added` |
| Xenomai Cobalt | OK | `Cobalt v3.3.3 [LTRACE]` |
| `/proc/xenomai` | OK | affinity clock faults heap latency registry sched timer version |
| `/proc/xenomai/latency` | OK | **3350 ns**（空闲） |
| `latency` 10s | OK | 典型 ~2 µs，最大 **206 µs**（QEMU/未调优，仅证明功能） |

## 结论

- Dovetail 6.18 + Xenomai 3.3.3 在 x86_64 QEMU 上**可编译、可启动、latency 可用**。
- 唯一的源码适配是 `__trace_puts`，量很小。
- 下一步：arm64 交叉编译（验证 `arch/arm64` 的 Dovetail 代码路径）→
  再到 QCOM 6.18.30 上做冲突探针。
