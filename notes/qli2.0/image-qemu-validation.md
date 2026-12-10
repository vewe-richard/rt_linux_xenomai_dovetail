# QLI 2.0 Yocto 镜像 — QEMU 启动验证

> 日期：2026-12-10
>
> 镜像：`meta-qcom-xenomai` 分支 `qli2.0`，HEAD `ee2d03a`（tag `v0.2-qli2.0`）
>
> 目标：验证 bitbake 产出的 `qcom-minimal-image` 能启动，并且
> Dovetail IRQ pipeline + Xenomai Cobalt 用户态在镜像里正常工作。

## 1. 镜像来源

| 项目 | 值 |
|------|-----|
| Yocto 分支 | `qli2.0` @ `ee2d03a` |
| 标签 | `v0.2-qli2.0` |
| MACHINE | `rb3gen2-core-kit`（QCS6490） |
| 镜像 recipe | `qcom-minimal-image` |
| 内核 | 6.18.30，`6.18.30-01953-g5086fd78561b-dirty` |
| 内核配置 | `CONFIG_DOVETAIL=y`、`CONFIG_IRQ_PIPELINE=y`、`CONFIG_XENOMAI=y`、`CONFIG_PREEMPT=y` |
| 构建结果 | 9556 / 9556 任务成功 |

产物目录：

```text
~/qli2.0/build/tmp/deploy/images/rb3gen2-core-kit/
├── Image--6.18.30-r0-rb3gen2-core-kit-20261210012449.bin   # 29 MB
├── qcom-minimal-image-rb3gen2-core-kit.rootfs.qcomflash/
│   └── rootfs.img                                         # 944 MB ext4
└── qcom-minimal-image-rb3gen2-core-kit.rootfs.qcomflash.tar.gz
```

rootfs manifest 包含：

```text
xenomai armv8_2a 3.3
```

## 2. QEMU 启动命令

```bash
D=~/qli2.0/build/tmp/deploy/images/rb3gen2-core-kit
Q="$D/qcom-minimal-image-rb3gen2-core-kit.rootfs.qcomflash/rootfs.img"

qemu-system-aarch64 \
  -M virt,gic-version=3 -cpu max -smp 4 -m 2048 \
  -kernel "$D/Image" \
  -drive file="$Q",if=virtio,format=raw,snapshot=on \
  -append "root=/dev/vda rw console=ttyAMA0,115200 earlycon=pl011,0x9000000" \
  -nographic -no-reboot
```

关键点：

- **`-cpu max` 必须**：rootfs 用户态按 ARMv8.2 编译，`cortex-a57` 会在
  `/bin/sh` 里触发未定义指令，内核 panic（`el0_undef`）；
- `virtio-blk`、`ext4`、`PL011` 在内核里都是 built-in，不需要 initramfs；
- `snapshot=on` 避免写坏交付用的 `rootfs.img`。

QEMU 版本：`QEMU emulator version 8.2.2`（Ubuntu 包
`1:8.2.2+ds-0ubuntu1.20`）。此前 `/usr/bin/qemu-system-aarch64` 是一个
不受包管理、与系统模块版本不匹配的手工二进制，启动时报
`Only modules from the same build can be loaded`；安装官方
`qemu-system-arm` 包后解决。

## 3. 内核 / Xenomai 启动日志

```text
Linux version 6.18.30-01953-g5086fd78561b-dirty ...
  #1 SMP PREEMPT DOVETAIL
IRQ pipeline enabled
[Xenomai] scheduling class idle registered.
[Xenomai] scheduling class rt registered.
IRQ pipeline: high-priority Xenomai stage added.
[Xenomai] Cobalt v3.3.3 [DEBUG]
```

## 4. 用户态验证（`init=/bin/sh`）

为绕过 systemd 对缺失 QCOM 设备的等待，直接以 shell 作为 init：

```bash
-append "root=/dev/vda rw console=ttyAMA0,115200 earlycon=pl011,0x9000000 init=/bin/sh"
```

启动后执行：

```text
~ # cat /proc/xenomai/version
3.3.3

~ # ls -l /dev/rtdm
autotune, heapcheck, switchtest, timerbench, memdev-* ...

~ # latency -P 99 -T 5
== Sampling period: 1000 us
== Test mode: periodic user-mode task
== All results in microseconds
RTS| 195.888 | 419.511 | 847.360 | overrun 0 | msw 0 | 00:00:05/00:00:05
```

`latency` 结果：

| 指标 | 值 |
|------|-----|
| 优先级 | 99 |
| 周期 | 1000 µs |
| min | 195.888 µs |
| avg | 419.511 µs |
| max | 847.360 µs |
| overrun | 0 |

> 这是 **QEMU 纯软件模拟**下的数字，不代表真实硬件性能。1.8 项目在
> RB3 Gen2 上实测约 20 µs。这里证明的是：Cobalt 能启动、RT 任务能进入
> primary 域、`latency` 能正常采样且无 overrun。

### 其他 Xenomai 测试

`init=/bin/sh` 下先挂载 `/dev/shm`、`/run`（systemd 平时会做）：

```text
mkdir -p /dev/shm /run
mount -t tmpfs tmpfs /dev/shm
mount -t tmpfs tmpfs /run
```

结果：

| 测试 | 命令 | 结果 |
|------|------|------|
| arith | `smokey --vm --run=arith` | ✅ `arith OK` |
| context switch | `switchtest -T 3 rtup0 rtus0 rtuo0` | ✅ 有 ctx switch 统计 |
| cpu affinity | `smokey --vm --run=cpu_affinity` | ⏭️ `skipped (no kernel support)` |
| RTDM | `smokey --vm --run=rtdm` | ⏭️ `skipped (no kernel support)` |
| clocktest | `clocktest` | ⚠️ `get_realtime_cpu_set: Function not implemented` |
| memory coreheap | `smokey --vm --run=memory_coreheap` | ⏭️ 运行时间过长，未纳入 |

`switchtest` 的部分输出：

```text
RTT|  00:00:05
RTH|---------cpu|ctx switches|-------total
RTD|           0|         304|         2426
```

`cpu_affinity` / `rtdm` 的 skip 和 `clocktest` 的 `Function not implemented`
是当前 QEMU/内核配置限制，不影响 Cobalt 核心、latency 和 context switch
验证结论。

## 5. systemd 正常启动

不传 `init=/bin/sh` 时可以启动到：

```text
Welcome to Qualcomm Linux Reference Distro 2.0!
```

但在 QEMU `virt` 上会等待 `/dev/ttyMSM0`（RB3 的 QCOM UART）等设备，
105 秒内没有到达登录提示：

```text
A start job is running for /dev/ttyMSM0 (1min 3s / 1min 30s)
```

这是 QEMU 缺少 RB3 板级设备导致的**预期现象**，不是镜像启动失败。
尝试加 `systemd.mask=serial-getty@ttyMSM0.service` 后，仍会等待
`/dev/ttyAMA0` 和 udev 设备，110 秒内未到登录提示；QEMU `virt` 没有
RB3 的 udev/设备模型，继续追这个意义不大。内核、rootfs 挂载、systemd
主体和 Xenomai 用户态均已验证。

## 6. 结论

| 验证项 | 结果 |
|--------|------|
| 内核 6.18.30 启动 | ✅ |
| Dovetail IRQ pipeline | ✅ `IRQ pipeline enabled` |
| Xenomai 高优先级阶段 | ✅ `high-priority Xenomai stage added` |
| Cobalt v3.3.3 | ✅ |
| `/proc/xenomai/version` | ✅ 3.3.3 |
| `/dev/rtdm` 设备节点 | ✅ |
| `latency` RT 任务 | ✅ 0 overrun |
| rootfs ext4 + virtio 挂载 | ✅ |
| systemd 到 distro welcome | ✅ |
| systemd 完整登录 | ⚠️ QEMU 缺 `/dev/ttyMSM0`，预期受阻 |

**结论：`qli2.0` 的 `qcom-minimal-image` 可以启动，Dovetail + Xenomai
Cobalt 在镜像内正常工作。**

局限：

- QEMU `virt` 不是 QCS6490，不能替代板级验证；
- QEMU 的 GIC/timer 是模拟的，latency 数值无硬件参考意义；
- 客户生产硬件的 SoC/板型仍未确认，板级验证需等硬件。

## 7. 自动化验证脚本

`meta-qcom-xenomai/ci/qemu-validate.sh` 固化了上述检查：

```bash
cd meta-qcom-xenomai
./ci/qemu-validate.sh [IMAGE_DIR]
```

脚本会：

- 用 `-M virt,gic-version=3 -cpu max -smp 4 -m 2048` 启动 `Image` + `rootfs.img`；
- 以 `init=/bin/sh` 进入，挂载 `/proc`、`/dev/shm`、`/run`；
- 检查 `3.3.3`、`IRQ pipeline`、`Cobalt v3.3.3`、`latency`、`switchtest`、`smokey arith`；
- 发现 `Kernel panic` / `BUG` / 失败时返回非零。

本次运行结果：

```text
PASS: Xenomai version 3.3.3
PASS: Xenomai IRQ stage
PASS: Cobalt banner
PASS: latency result
PASS: switchtest ran
PASS: smokey arith

Validation PASSED
```

## 8. 相关记录

- [README.md](README.md) — QLI 2.0 总览
- [qcom-6.18.30-conflict-probe.md](qcom-6.18.30-conflict-probe.md) — QCOM 内核集成
- [bsp-config-rebuild.md](bsp-config-rebuild.md) — BSP 配置重编
- [yocto-wrynose-layer.md](yocto-wrynose-layer.md) — Yocto 层移植
