# Step 0 Runbook — Dovetail 6.18 + Xenomai 3.3.3 on x86_64 QEMU

> 用途：QLI 2.0 迁移的"低成本验证层"。这份文档记录**实际执行的命令、每步的验证方式、
> 以及正反两个判据**，方便将来复现、对比（arm64 / QCOM）或向客户说明测试方法。
>
> 执行日期：2026-12-05　执行机器：Laptop（Ubuntu 24.04, gcc 13.3, 12 核）
> 结果分析见 [dovetail-6.18-qemu.md](dovetail-6.18-qemu.md)

## 0. 环境前提

```bash
# Laptop 走代理
export https_proxy=http://127.0.0.1:12334 http_proxy=http://127.0.0.1:12334

# 依赖
gcc make flex bison bc cpio qemu-system-x86_64
ls /dev/kvm                       # 用户在 kvm 组，QEMU 不需要 sudo
```

rootfs：`/home/richard/work/images/ubuntu/server/image-8G.img`
（1.8 Step 0 留下的 Ubuntu 镜像，内含 `/usr/xenomai` 3.3.3，正好与本次版本一致）

## 1. 拉两棵源码树

```bash
git clone --depth=1 --filter=blob:none -b v6.18.y-dovetail \
  https://gitlab.com/Xenomai/linux-dovetail.git linux-dovetail-6.18

git clone --depth=1 -b stable/v3.3.x \
  https://gitlab.com/Xenomai/xenomai3/xenomai.git xenomai
```

验证：

```bash
git -C linux-dovetail-6.18 log -1 --format='%h %ad %s' --date=short
# 25788a6f4 2026-02-16 arm64: irq_pipeline: Cleanup demotion check for el1
sed -n '1,5p' linux-dovetail-6.18/Makefile     # VERSION=6 PATCHLEVEL=18 SUBLEVEL=65
cat xenomai/config/version-label               # 3.3.3
```

## 2. 把 Xenomai 接进内核树

```bash
bash xenomai/scripts/prepare-kernel.sh \
  --linux=$PWD/linux-dovetail-6.18 --arch=x86 --verbose
```

输出：

```
IRQ pipeline found - bypassing patch.
IRQ pipeline installed.
Links installed.
Build system ready.
```

验证"接线"确实生效：

```bash
readlink linux-dovetail-6.18/kernel/xenomai/posix/syscall.c
# → /home/richard/.../xenomai/kernel/cobalt/posix/syscall.c
grep -n "xenomai" linux-dovetail-6.18/kernel/Makefile
# 212:obj-$(CONFIG_XENOMAI) += xenomai/
```

## 3. 配置

```bash
cd linux-dovetail-6.18
make x86_64_defconfig
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
make olddefconfig
```

验证（三个必须 `=y`）：

```bash
grep -E "^CONFIG_(IRQ_PIPELINE|DOVETAIL|XENOMAI)=" .config
```

## 4. 编译（第一次会失败）

```bash
make -j12 > /tmp/build-dovetail-6.18.log 2>&1
```

定位错误（不要只看最后一行）：

```bash
grep -n -E "error:|Error [0-9]" /tmp/build-dovetail-6.18.log | head
# kernel/xenomai/posix/syscall.c:202: error: too many arguments to function '__trace_puts'
```

确认内核侧新签名：

```bash
grep -rn "__trace_puts" include/linux/trace_printk.h
# 151: extern int __trace_puts(unsigned long ip, const char *str);
```

修复（改链接目标 `xenomai/kernel/cobalt/posix/syscall.c`）：

```c
len = cobalt_strncpy_from_user(buf, str, sizeof(buf) - 1);
if (len < 0)
        return -EFAULT;
buf[len] = '\0';

#ifdef CONFIG_TRACING
__trace_puts(_THIS_IP_, buf);          /* 6.18: 去掉长度参数 */
#endif
```

重编并验证成功标志：

```bash
make -j12 > /tmp/build-dovetail-6.18.log 2>&1
tail -3 /tmp/build-dovetail-6.18.log
# BUILD   arch/x86/boot/bzImage
# Kernel: arch/x86/boot/bzImage is ready  (#1)
ls -lh arch/x86/boot/bzImage      # 14M
```

## 5. 启动 QEMU

```bash
qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 4096 \
  -kernel linux-dovetail-6.18/arch/x86/boot/bzImage \
  -append "root=/dev/sda1 rw console=ttyS0" \
  -drive file=/home/richard/work/images/ubuntu/server/image-8G.img,format=raw,snapshot=on \
  -netdev user,id=n0,hostfwd=tcp::10003-:22 \
  -device e1000,netdev=n0,mac=52:54:98:76:00:03 \
  -nographic -no-reboot > /tmp/qemu-6.18-console.log 2>&1
```

要点：

- 镜像属主是 richard → **不需要 sudo**（`qemu-test.sh` 里的 sudo 可以去掉）；
- `snapshot=on` → 写操作进临时 COW 文件，**不改原镜像**；
- `hostfwd=tcp::10003-:22` → SSH 从 `localhost:10003` 进入。

等待就绪（成功/失败都有判据）：

```bash
for i in $(seq 1 150); do
  grep -qE "Kernel panic|Cannot open root|Unable to mount root" /tmp/qemu-6.18-console.log \
    && { echo BOOT_FAIL; exit 1; }
  timeout 1 bash -c '</dev/tcp/127.0.0.1/10003' 2>/dev/null \
    && { echo READY_SSH; exit 0; }
  sleep 1
done
echo TIMEOUT
```

## 6. 进入系统验证

```bash
ssh -p 10003 -o StrictHostKeyChecking=no -o BatchMode=yes root@127.0.0.1 '
  uname -r
  dmesg | grep -iE "IRQ pipeline|Cobalt|Xenomai" | head
  cat /proc/xenomai/version
  cat /proc/xenomai/latency
  ls /proc/xenomai/
'
```

实际输出：

```
6.18.65-g25788a6f480e-dirty
[    0.068160] IRQ pipeline enabled
[    0.589616] [Xenomai] scheduling class idle registered.
[    0.590725] [Xenomai] scheduling class rt registered.
[    0.591811] IRQ pipeline: high-priority Xenomai stage added.
[    0.598772] [Xenomai] Cobalt v3.3.3 [LTRACE]
3.3.3
3350
```

| 输出 | 证明了什么 |
|------|-----------|
| `uname -r` = 6.18.65-g25788a6f | 运行的是刚编译的 Dovetail 内核 |
| `IRQ pipeline enabled` | Dovetail pipeline 启动早期已接管中断 |
| `high-priority Xenomai stage added` | Xenomai oob 中断 stage 注册成功 |
| `Cobalt v3.3.3 [LTRACE]` | Cobalt 核心初始化完成（built-in） |
| `/proc/xenomai/version` | 内核/用户态协议版本匹配 |
| `/proc/xenomai/latency` | 内核维护的启动以来最坏延迟（ns），非测试结果 |

## 7. 跑真正的 latency 测试

```bash
ssh -p 10003 root@127.0.0.1 '
  timeout -s INT 12 /usr/xenomai/bin/latency 2>&1 | tail -12
  dmesg | grep -iE "BUG|WARNING|Oops|panic|splat" | head
'
```

输出（RTS 为汇总行；列 = min / avg / max，单位 µs）：

```
RTS|      1.352|      2.574|    206.534|       5|     0|    00:00:10/00:00:10
```

结论：功能链路通；**QEMU 未调优，数字不代表目标板性能**（1.8 的 RB3 实测 ~20 µs）。

## 8. 结果与后续

| 项 | 值 |
|----|-----|
| 编译 | 1 次 API 适配后通过（`__trace_puts`） |
| 启动 | OK，SSH 可达 |
| Cobalt | v3.3.3，built-in |
| latency | 空闲 3350 ns；10 秒测试 max 206 µs |

后续：

1. L1 — arm64 交叉编译（`ARCH=arm64`，独立 worktree）
2. L2 — arm64 QEMU 启动（最小 initramfs，`-M virt -smp 2`）
3. QCOM 6.18.30 冲突探针（`git am --3way`）

## 备注

- `/tmp` 下的构建日志和串口日志是临时文件，关键输出已摘录到本文档；
- 源码树版本、修复内容和验证结果以 [dovetail-6.18-qemu.md](dovetail-6.18-qemu.md) 为准；
- 1.8 项目的等价记录：`notes/step0/NOTES-step0-validate.md`。
