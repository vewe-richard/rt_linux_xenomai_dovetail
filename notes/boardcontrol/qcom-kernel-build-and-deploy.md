# QCOM 内核编译与部署 — RB3 Gen2 Vision Kit

**日期**: 2026-05-20
**目标**: 编译 ./qcom 内核源码，部署到板子，验证启动
**最终结果**: ✅ qcom 树(kernel 6.6.119) 成功编译并启动到完整系统(systemd)

## 源码改动（仅 2 处）

qcom 树(QCLINUX 1.0) 需要 **2 个必要改动** 才能编译:

```diff
# 1. drivers/firmware/Makefile — trace header include 路径
qcom-scm-objs += qcom_scm.o qcom_scm-smc.o qcom_scm-legacy.o
+CFLAGS_qcom_scm-smc.o += -I$(src)

# 2. drivers/soc/qcom/Makefile — trace header include 路径
obj-$(CONFIG_QCOM_PMIC_PDCHARGER_ULOG) += pmic_pdcharger_ulog.o
+CFLAGS_pmic_pdcharger_ulog.o := -I$(src)
```

> 这是 QCOM trace header 位于 driver 目录而非标准 `include/trace/events/` 路径的已知问题。
> 不改这两个文件会报 `fatal error: ./qcom_scm_trace.h: No such file or directory`。

内核配置改动（编译时通过 `./scripts/config` 设置，不影响源码）:
- `CONFIG_QCOM_WDT=n`, `CONFIG_QCOM_WDT_CORE=n` — 禁用 watchdog（必须）
- `CONFIG_INITRAMFS_SOURCE=/tmp/initramfs` — 嵌入 initramfs（必须）
- `CONFIG_BLK_DEV_INITRD=y` — 加载外部 initrd（必须）

## 环境

| 项目 | 值 |
|------|------|
| 内核源码 | `./qcom/` — QCLINUX 1.0 base, kernel 6.6.119 |
| 交叉编译器 | `aarch64-linux-gnu-gcc` (Ubuntu 13.3.0) |
| 编译主机 | rb3@rb3dev |
| 目标板 | QCS6490 RB3 Gen2 Vision Kit, QLI 1.8 |

## 源码修复（必须）

qcom 树有两个 trace header 的 include 路径问题，编译前必须修复：

### 修复 1: drivers/firmware/Makefile

```bash
# 文件: drivers/firmware/Makefile
# 在 qcom-scm-objs 行后添加:
CFLAGS_qcom_scm-smc.o += -I$(src)
```

### 修复 2: drivers/soc/qcom/Makefile

```bash
# 文件: drivers/soc/qcom/Makefile
# 在 pmic_pdcharger_ulog.o 行后添加:
CFLAGS_pmic_pdcharger_ulog.o := -I$(src)
```

## 交叉编译工具链安装

```bash
sudo apt-get install -y gcc-aarch64-linux-gnu make build-essential flex bison libssl-dev bc
```

## 内核编译（两种方式）

### 方式 A: 用板子原厂 config（推荐 — 与板子运行内核完全一致）

```bash
cd ./qcom

# 从板子导出正在运行的内核配置
adb shell "zcat /proc/config.gz" > .config

# 编译
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
# 产物: arch/arm64/boot/Image (~36MB)
```

### 方式 B: 用 qcom_defconfig + 关键配置覆盖

```bash
cd ./qcom
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- qcom_defconfig

# 确保关键选项:
./scripts/config --enable CONFIG_EXT4_FS
./scripts/config --enable CONFIG_SCSI_UFS_QCOM
# ... 其他 QCOM 平台选项
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
```

> **注意**: 方式 A 编出的内核仍可能无法挂载 rootfs。
> 因为 QLI 1.8 的内核版本号带 `-dirty`，表示 Yocto 构建时有未提交的本地补丁。
> 这些补丁不在 QCLINUX 1.0 clean tree 中。
> **需要用 initramfs 方式启动**（见下节）。

## Initramfs 启动方式

由于 qcom clean tree 缺少 QLI 1.8 的未提交补丁（rootfs 挂载相关），直接编译的内核无法挂载 UFS rootfs。
通过 initramfs 启动可以绕过此问题，让内核直接进入 RAM shell。

### Step 1: 编译静态 busybox

```bash
cd /tmp
wget https://busybox.net/downloads/busybox-1.36.1.tar.bz2
tar xf busybox-1.36.1.tar.bz2 && cd busybox-1.36.1
make defconfig
sed -i 's/^# CONFIG_STATIC is not set/CONFIG_STATIC=y/' .config
# 如果 tc applet 编译失败:
sed -i 's/CONFIG_TC=y/# CONFIG_TC is not set/' .config
make -j8 CROSS_COMPILE=aarch64-linux-gnu-
# 产物: busybox (~2.1MB, statically linked)
```

### Step 2: 构建 initramfs 目录

```bash
mkdir -p /tmp/initramfs/{bin,dev,proc,sys,etc,tmp}
cp /tmp/busybox-1.36.1/busybox /tmp/initramfs/bin/busybox
cd /tmp/initramfs/bin
for cmd in sh ls cat mount cp echo sleep mknod mdev grep dmesg reboot mkdir; do
  ln -sf busybox $cmd
done
ln -sf busybox /tmp/initramfs/bin/cttyhack

cat > /tmp/initramfs/init << 'INITEOF'
#!/bin/sh

mount -t proc none /proc
mount -t sysfs none /sys
mount -t devtmpfs none /dev

echo "=== initramfs ready ===" > /dev/kmsg
echo "Kernel: $(cat /proc/version)" > /dev/kmsg
echo "V" > /dev/watchdog 2>/dev/null

# Wait for root device (max 30s)
echo "Waiting for root device..." > /dev/kmsg
for i in $(busybox seq 1 30); do
  if [ -b /dev/sda3 ]; then
    echo "Found /dev/sda3 after ${i}s" > /dev/kmsg
    break
  fi
  sleep 1
done

if [ -b /dev/sda3 ]; then
  busybox mkdir -p /newroot
  mount -t ext4 /dev/sda3 /newroot 2>/dev/kmsg

  # OSTree: find the actual deployment root
  OSTREE_DEPLOY=$(busybox ls -d /newroot/ostree/deploy/poky/deploy/*.0 2>/dev/null | head -1)

  if [ -n "$OSTREE_DEPLOY" ] && [ -d "$OSTREE_DEPLOY/sbin" ]; then
    echo "OSTree deployment: $OSTREE_DEPLOY" > /dev/kmsg

    busybox mkdir -p /realroot
    mount --bind "$OSTREE_DEPLOY" /realroot
    mount -t proc none /realroot/proc
    mount -t sysfs none /realroot/sys
    mount -o bind /dev /realroot/dev

    echo "Switching root to OSTree deployment..." > /dev/kmsg
    exec switch_root /realroot /sbin/init
  fi
fi

# Fallback shell
echo "Falling back to shell" > /dev/kmsg
while true; do
  /bin/cttyhack /bin/sh
  sleep 1
done
INITEOF
chmod +x /tmp/initramfs/init
```

> **关键**: 必须用 `cttyhack` 而非 `setsid` 或直接的 `/bin/sh`。
> `cttyhack` 是 busybox 内置工具，专门为 initramfs 场景设计，
> 正确设置 controlling terminal 并连接 stdin/stdout/stderr。
> 没有它，shell 会立即收到 EOF 并退出。

### Step 3: 编译带嵌入 initramfs 的内核

```bash
cd ./qcom

# 从板子获取 config
adb shell "zcat /proc/config.gz" > .config

# 关键配置
./scripts/config --set-str CONFIG_INITRAMFS_SOURCE /tmp/initramfs
./scripts/config --enable CONFIG_BLK_DEV_INITRD

# 禁用 QCOM watchdog（必须！否则 11s 后 bark 复位板子）
./scripts/config --disable CONFIG_QCOM_WDT
./scripts/config --disable CONFIG_QCOM_WDT_CORE

# 验证:
grep -E "CONFIG_INITRAMFS_SOURCE|CONFIG_BLK_DEV_INITRD|CONFIG_QCOM_WDT" .config
# 应输出:
# CONFIG_BLK_DEV_INITRD=y
# CONFIG_INITRAMFS_SOURCE="/tmp/initramfs"
# # CONFIG_QCOM_WDT is not set
# # CONFIG_QCOM_WDT_CORE is not set

# 清理旧 initramfs 数据并编译
rm -f usr/initramfs_data.cpio*
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
# 产物: arch/arm64/boot/Image (~37MB, 含 1.2MB initramfs)
```

> **注意**: 编译后必须再次验证 `CONFIG_INITRAMFS_SOURCE` 没被清空。
> `CONFIG_BOOT_CONFIG` 在某些情况下会强制 `CONFIG_BLK_DEV_INITRD=y`，
> 但禁用 BOOT_CONFIG 后 BLK_DEV_INITRD 保持 y 不受影响。

## Kernel Backup & Recovery (No-QDL Fast Iteration)

每次改内核后不再需要 QDL 恢复。备份原厂内核到 ESP，测试失败时串口恢复。

### 一次设置

```bash
# 板子正常启动（原厂内核 + ADB）后执行一次:
adb shell "
KERNEL_ESP=/boot/ostree/poky-71d57.../vmlinuz-6.6.119-...
cp \$KERNEL_ESP /boot/ostree/original-vmlinuz.backup

cat > /boot/ostree/recover-original.sh << 'EOF'
#!/bin/sh
echo 'Restoring original kernel...'
cp /boot/ostree/original-vmlinuz.backup /boot/ostree/poky-71d57.../vmlinuz-6.6.119-...
sync
echo 'Done. Run: reboot -f'
EOF
chmod +x /boot/ostree/recover-original.sh
"
```

### 迭代流程

```
push new kernel (ADB) → reboot
  ├── 成功 → 继续迭代
  └── 失败 → 串口: /boot/ostree/recover-original.sh && reboot -f
        → 原厂内核回来 → ADB 可用 → 继续迭代
```

> **关键**: 备份放在 ESP (`/boot/ostree/`) 而不是 `/root/` 或 `/var/persist/`。
> 原因见下方"常见错误"。

## 常见错误（已踩坑）

### Step 4: 创建外部 initrd 文件

```bash
cd /tmp/initramfs
find . | cpio -o -H newc | gzip > /tmp/initrd.img
# 产物: /tmp/initrd.img (~1.2MB)
```

内核有嵌入 initramfs，但也需要推外部 initrd 到 ESP，
因为 bootloader 的 `initrd=` 参数会优先加载外部 initrd。
两者内容保持一致。

### Step 5: 部署到板子

```bash
cd ./qcom

# 推送到板子 tmpfs（vfat 不可靠，先放 tmpfs 再 mount ESP 写）
adb push arch/arm64/boot/Image /var/volatile/new-image
adb push /tmp/initrd.img /var/volatile/new-initrd

# ESP 路径（QLI 1.8 OSTree 布局）:
INITRD="/mnt/ostree/poky-71d571264472a28e4d246c1bc728aad56fc143f40eb1b8257d233f728024c358/initramfs-6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty.img"
KERNEL="/mnt/ostree/poky-71d571264472a28e4d246c1bc728aad56fc143f40eb1b8257d233f728024c358/vmlinuz-6.6.119-qli-1.8-ver.1.1-06201-g380a343250d3-dirty"

adb shell "
mount /dev/sda1 /mnt
cp /var/volatile/new-image $KERNEL
cp /var/volatile/new-initrd $INITRD
sync
umount /mnt
"

# Power cycle 测试
curl -s "http://10.0.198.19/relay/1?turn=off"
sleep 5
curl -s "http://10.0.198.19/relay/1?turn=on"
```

### Step 6: 验证

通过串口 console 查看:
```bash
sudo screen /dev/ttyACM0 115200
```

预期输出:
```
=== initramfs ready ===
Kernel: Linux version 6.6.119-...
/ #
```

按 Enter 应看到 shell 提示符响应。

**注意**: 如果发现 `shell exited, restarting...` 循环打印，说明串口连接有问题。
应检查 `cttyhack` 是否正确编译进 busybox 以及 init 脚本是否正确。

## Step 7: 挂载 rootfs 并 chroot

内核启动到 initramfs shell 后，可以挂载板子上的 rootfs 并 chroot 进去。
注意：`/dev/sda3` 不是传统 rootfs，而是 OSTree 顶层目录，实际 rootfs 在 deploy 子目录下：

```bash
busybox mkdir -p /mnt
mount /dev/sda3 /mnt
ls /mnt
# → boot/  lost+found/  ostree/

# OSTree 部署位于子目录
ostree_deploy=$(busybox ls -d /mnt/ostree/deploy/poky/deploy/*.0 | head -1)
echo $ostree_deploy
# → /mnt/ostree/deploy/poky/deploy/0140a288...0

# Bind mount 部署目录后 chroot
busybox mkdir -p /realroot
mount --bind "$ostree_deploy" /realroot
busybox mount -t proc none /realroot/proc
busybox mount -t sysfs none /realroot/sys
busybox mount -o bind /dev /realroot/dev
busybox chroot /realroot /bin/bash
```

## 最终结果 — Initramfs + switch_root 全自动启动

使用上述 init 脚本（自动发现 OSTree deployment → switch_root），板子从 qcom 树内核
成功启动到完整系统：

```
=== initramfs ready ===
Kernel: Linux version 6.6.119-qli-1.8-ver.1.1-16547-g380a343250d3-dirty
Found /dev/sda3 after 1s
OSTree deployment: /newroot/ostree/deploy/poky/deploy/0140a288...0
Switching root to OSTree deployment...
Starting OSTree Remount OS/ Bind Mounts...
[  OK  ] Finished OSTree Remount OS/ Bind Mounts.
[  OK  ] Started Android Debug Bridge
...
Qualcomm Linux 1.8-ver.1.1 qcs6490-rb3gen2-vision-kit ttyMSM0
qcs6490-rb3gen2-vision-kit login:
```

> **已知问题**: USB gadget (05c6:9135) 未启动 — DWC3 probe defer (err=-517)，
> 因缺 `qupv3fw.elf` 固件。这是 QLI 1.8 的 `-dirty` 补丁差异之一。
> 不影响内核启动、串口登录和后续 Dovetail 开发。

## 板子恢复

如果新内核 panic 无法 ADB，通过 QDL 恢复：

```bash
# 进入 QDL 模式
curl -s "http://10.0.198.20/relay/0?turn=on"  # F_DL 按下
sleep 2
curl -s "http://10.0.198.19/relay/1?turn=off"  # 断电
sleep 8
curl -s "http://10.0.198.19/relay/1?turn=on"   # 上电
sleep 20
curl -s "http://10.0.198.20/relay/0?turn=off"  # F_DL 松开

# 刷入原始 efi
cd /home/rb3/jiang/target/qcs6490-rb3gen2-vision-kit/qcom-multimedia-image
sudo qdl prog_firehose_ddr.elf rawprogram0.xml patch0.xml

# 重新进入 QDL，补刷 GPT
# [重复 QDL 进入步骤]
sudo qdl prog_firehose_ddr.elf rawprogram0-gpt.xml patch0.xml rawprogram3.xml patch3.xml rawprogram5.xml patch5.xml
```

## 关键经验教训

1. **qcom 树仅需 2 行 Makefile 修改即可编译** — `drivers/firmware/` 和 `drivers/soc/qcom/` 各加一个 CFLAGS
2. **QCLINUX 1.0 tree ≠ QLI 1.8 内核** — 同一 git commit `380a343250`，但 QLI 1.8 有 `-dirty` 补丁
3. **OSTree 根文件系统不在分区根目录** — 实际 rootfs 在 `/ostree/deploy/poky/deploy/<hash>.0/`
4. **Initramfs 是连接 qcom 树与板子的桥梁** — 等待 UFS 就绪 → 挂载 → 发现 OSTree → switch_root
5. **`cttyhack` 是 initramfs shell 的关键** — 无它则 shell 立即收到 EOF 退出
6. **`CONFIG_QCOM_WDT` 必须禁用** — bark_time=11s，不 pet 必定复位
7. **`CONFIG_INITRAMFS_SOURCE` 可能被 make 清空** — 编译后必须验证
8. **外部 initrd 优先级 > 嵌入 initramfs** — 两者内容必须一致，都推送到 ESP
9. **`rootwait` 对 UFS 驱动无效** — UFS 是异步 probe，rootwait 等待时设备因缺少固件/驱动未初始化
10. **`root=/dev/sda3` 可以挂载分区但找不到 `/sbin/init`** — 因 rootfs 在 OSTree 子目录
11. **vfat ESP 写入不可靠** — mount → cp → sync → umount 是最可靠方式
12. **板子 panic 后通过 QDL 恢复** — 9008 模式始终可用，是最终安全网
13. **USB gadget 失效是 firmware/PHY 问题** — 不影响内核启动和串口登录

## 常见错误（已踩坑，避免重犯）

### 1. 备份放 /root/ → 重启丢失
- **错误**: `adb shell "cp kernel /root/backup/"` — 以为 `/root/` 在 ext4 上
- **事实**: Dovetail 内核通过 initramfs + switch_root 启动后，`/` 是 **tmpfs overlay**，/root/ 内重启即丢失
- **修复**: 备份放 ESP (`/boot/ostree/`) 或 `/var/persist/`（但后者只有 30MB）

### 2. /var/persist/ 空间不足
- **错误**: 43MB 内核备份放 `/var/persist/`（30MB 分区，Xenomai 已占 1.2MB）
- **事实**: `cp` 部分成功（只写了 12MB），脚本 `cat >` 写了 0 字节
- **修复**: ESP 有 512MB，放 ESP

### 3. ESP vfat 写入不可靠
- **错误**: 直接用 `adb push` 到 `/boot/ostree/.../vmlinuz`
- **事实**: vfat 通过 ADB 推可能静默失败（内核版本不变、文件未替换）
- **修复**: `mount /dev/sda1 /mnt && cp /var/volatile/new-image $KERNEL && sync && umount /mnt`

### 4. `git apply` 对 symlink→file 静默失败
- **错误**: `git apply dovetail-combined.patch` 返回 0 但文件未创建
- **事实**: typechange (symlink→file) 的 diff 被 git apply 跳过
- **修复**: 用 `patch -p1 < file.patch`

### 5. CONFIG_INITRAMFS_SOURCE 被 make 清空
- **错误**: `./scripts/config --set-str CONFIG_INITRAMFS_SOURCE /tmp/initramfs` 后 `make` 完了发现是空字符串
- **修复**: 编译后必须 `grep CONFIG_INITRAMFS_SOURCE .config` 验证

### 6. CONFIG_BLK_DEV_INITRD=n 导致嵌入 initramfs 不加载
- **错误**: 想禁用外部 initrd，但嵌入 initramfs 也不工作了
- **事实**: 需要 `CONFIG_BLK_DEV_INITRD=y`

### 7. QDL 恢复后忘记同时推送 initrd
- **错误**: QDL restore 写入空 initrd，然后只推送 kernel Image
- **结果**: `Kernel panic - VFS: Unable to mount root fs`
- **修复**: 每次 QDL restore 后，必须 kernel + initrd 一起推送

## QLI 1.8 OSTree 启动布局

```
ESP (/dev/sda1, vfat, 512MB, mount /boot)
├── EFI/BOOT/bootaa64.efi          ← UEFI bootloader
├── loader/entries/ostree-1+3.conf ← systemd-boot 配置
│     title Qualcomm Linux 1.8-ver.1.1
│     linux /ostree/poky-<hash>/vmlinuz-6.6.119-...
│     initrd /ostree/poky-<hash>/initramfs-6.6.119-...
│     options root=LABEL=otaroot rootfstype=ext4 console=ttyMSM0,115200n8 ...
└── ostree/poky-<hash>/
    ├── vmlinuz-6.6.119-...        ← 内核 (UKI format, ~36MB)
    └── initramfs-6.6.119-...img   ← initrd (可替换)
```

内核替换只需修改 `vmlinuz-*` 和 `initramfs-*` 两个文件。

## 串口 Console

```bash
sudo screen /dev/ttyACM0 115200
# 退出: Ctrl+A, k, y
# 或
sudo stty -F /dev/ttyACM0 115200
sudo cat /dev/ttyACM0 | tr "\r" "\n"
```
