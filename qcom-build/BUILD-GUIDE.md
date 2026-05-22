# QCOM Linux Yocto Build Guide — RB3 Gen2 Vision Kit

本指南用于在全新 Ubuntu 22.04 服务器上，从零构建 QCOM Linux + meta-qcom-realtime 镜像。
后续修改为 meta-qcom-xenomai 时同步更新本指南。

---

## 0. 前置条件

| 项 | 要求 |
|---|------|
| OS | Ubuntu 22.04 LTS（推荐）或 24.04 |
| CPU | x86_64，4 核以上 |
| 内存 | ≥ 16 GB |
| 磁盘 | ≥ 300 GB 空闲（swap > 32 GB） |
| 权限 | sudo |

## 1. 安装宿主机依赖

```bash
sudo apt update
sudo apt install -y \
  build-essential chrpath debianutils diffstat file gawk gcc git \
  iputils-ping libacl1 locales python3 python3-git python3-jinja2 \
  python3-pexpect python3-pip python3-subunit socat texinfo unzip \
  wget xz-utils zstd repo
```

## 2. 配置代理（如需要）

如果网络需要代理才能访问外网，使用 `proxy.sh` 统一配置。它会自动检测宿主机/Docker 环境：

```bash
source proxy.sh
```

> `proxy.sh` 将 `PROXY_PORT` 和 `PROXY_HOST` 设置为环境变量。
> 宿主机用 `127.0.0.1`，Docker 容器内自动用宿主机网关 IP。
> 如需指定端口或地址：`PROXY_PORT=12334 PROXY_HOST=10.0.0.1 source proxy.sh`
>
> **注意**：宿主机代理服务需监听 `0.0.0.0` 而非 `127.0.0.1`（否则容器访问不到）。
> git / curl / bitbake 都会使用这些代理变量。

## 3. 创建 Workspace

```bash
# 选择一个剩余空间 ≥ 300 GB 的目录
mkdir -p ~/work/2026/xenomai/qcom-build
cd ~/work/2026/xenomai/qcom-build
```

## 4. 同步 Yocto 源码 (repo sync)

```bash
repo init -u https://github.com/qualcomm-linux/qcom-manifest \
          -b qcom-linux-scarthgap \
          -m qcom-6.6.119-QLI.1.8-Ver.1.1.xml

repo sync -c -j8
```

> `-c` 仅下载当前分支，`-j8` 并行线程数。

## 5. 添加 meta-qcom-realtime 层（参考层）

```bash
git clone https://github.com/qualcomm-linux/meta-qcom-realtime \
          -b qcom-6.6.119-QLI.1.8-Ver.1.1_realtime-linux-1.1 \
          layers/meta-qcom-realtime
```

> 这一步会以 detached HEAD 克隆到指定 tag，正常现象，不影响构建。

## 6. 方式 A：宿主机直接构建

### 6.1 配置环境

```bash
source proxy.sh                       # 如需要
export EXTRALAYERS="meta-qcom-realtime"
MACHINE=qcs6490-rb3gen2-vision-kit \
  DISTRO=qcom-wayland \
  source setup-environment
```

### 6.2 编译

```bash
bitbake qcom-multimedia-image
```

## 6. 方式 B：Docker 容器构建（推荐，隔离宿主机）

### 6.1 拉取容器镜像

```bash
docker pull crops/poky:ubuntu-22.04
```

### 6.2 启动容器

```bash
cd ~/work/2026/xenomai/qcom-build

# 确保容器内可写：使 workspace 目录可被任意 UID 写
chmod -R 777 build-qcom-wayland sstate-cache downloads 2>/dev/null

docker run --rm -it \
  -e LOCAL_USER_ID=$(id -u $USER) \
  -v $(pwd):/work \
  crops/poky:ubuntu-22.04 \
  --workdir=/work /bin/bash
```

> **重要**：容器内用户 UID 可能与宿主机不同。`chmod 777` 确保双方都能读写。如果之前构建过且容器已停止，先执行 `chmod -R 777 build-qcom-wayland` 再进容器。

### 6.3 容器内首次配置

进入容器后，先确保 workspace 目录可写：

```bash
# 若 build-qcom-wayland 是之前宿主机创建的，需要重新创建
rm -rf /work/build-qcom-wayland
mkdir -p /work/build-qcom-wayland
```

### 6.5 容器内配置代理（如需要）

```bash
source proxy.sh
```

> 与宿主机共用同一个 `proxy.sh`，自动检测 Docker 环境并指向宿主机 IP。

### 6.6 容器内配置并编译

```bash
source proxy.sh                       # 如需要
export EXTRALAYERS="meta-qcom-realtime"
MACHINE=qcs6490-rb3gen2-vision-kit \
  DISTRO=qcom-wayland \
  source setup-environment

# 无 Qualcomm 账号用户（不需要专有多媒体固件）：
#   qcom-minimal-image:   最小 rootfs，可启动到 shell（推荐）
#   qcom-console-image:   含 packagegroup-qcom，会拉专有固件（有认证墙）
bitbake qcom-minimal-image

# 有 Qualcomm 账号用户（需配置 .netrc + PAT token）：
# bitbake qcom-multimedia-image
```

### 6.7 容器退出后

Workspace 目录（含 build 产物）保留在宿主机，下次进入容器重复 6.2 ~ 6.4 即可。

## 7. 构建产物

成功后镜像位于：

```
<workspace>/build-qcom-wayland/tmp-glibc/deploy/images/qcs6490-rb3gen2-vision-kit/
```

`qcom-minimal-image` 关键文件：

| 文件 | 说明 |
|------|------|
| `qcom-minimal-image/` | 可直接刷机的完整镜像目录（含 dtb、efi、gpt 分区表等 QCOM 固件） |
| `qcom-minimal-image-*.rootfs.ext4` | EXT4 rootfs 镜像 |
| `qcom-minimal-image-*.rootfs.ota-ext4` | OTA 用 EXT4 镜像 |
| `qcom-minimal-image-*.rootfs.ota.tar.xz` | OTA 压缩包（可直接用于 OTA 更新） |

构建磁盘用量参考：~212 GB（233 GB 分区上，含 downloads 和 sstate-cache）。

## 8. 常见问题

### 磁盘空间不足（No space left on device）
构建过程需要大量临时空间（30-50 GB）。如果磁盘满，各种 recipe 会随机失败（headers, curl, git clone 等）。
**修复**：
```bash
# 清理已失败的构建产物
rm -rf build-qcom-wayland/tmp-glibc/work/*/*/temp

# 可选：清理 sstate 缓存（之后需重新编译）
# rm -rf build-qcom-wayland/sstate-cache
```
**预防**：确保 workspace 分区有 ≥ 50 GB 空闲空间。

### 磁盘满后 git clone 损坏
磁盘满时，git clone 可能中途失败导致 `.git` 目录不完整或残留 `.lock` 文件。
**修复**：
```bash
# 在容器内运行（需要完整环境变量）
MACHINE=qcs6490-rb3gen2-vision-kit \
  DISTRO=qcom-wayland \
  source setup-environment
bitbake -c cleansstate <failed-recipe>   # 如 qcacld-wlan
# 或手动删除：
rm -rf /work/downloads/git2/<corrupted-repo>.git*
rm -rf /work/build-qcom-wayland/tmp-glibc/work/*/<failed-recipe>
```
**预防**：构建前确保磁盘空间充足。

### 磁盘满后 sstate 损坏（packages-split 缺失）
磁盘满时删除 work 目录后，部分 recipe 的 sstate 缓存可能不完整，即使 cleansstate 也无法修复。
**症状**：`FileNotFoundError: packages-split` 目录缺失（如 `packagegroup-qcom-vm-host`）
**修复**：
```bash
# 在容器内运行（需要完整环境变量）
MACHINE=qcs6490-rb3gen2-vision-kit \
  DISTRO=qcom-wayland \
  source setup-environment
bitbake -c cleansstate <failed-recipe>
bitbake qcom-minimal-image   # 会重建该 recipe 和后续依赖
```
**经验**：不要手动 `rm -rf work`，始终用 `bitbake -c cleansstate` 清理损坏的 recipe。如果已误删 work 目录，删除 build 目录后重建是最可靠的方式。

### 增加 Swap（构建内存不足时）
```bash
sudo fallocate -l 64G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
```

### repo sync 失败
```bash
# 减少并行线程，重试
repo sync -c -j4 --fail-fast
```

### BitBake fetcher 错误（软件源认证）
- `qcom-multimedia-image` 包含专有固件（fastrpc, camx 等），从 `softwarecenter.qualcomm.com` 下载，**需要 Qualcomm 账号**。
- 如未注册/无凭据：改用 `qcom-console-image`（不含多媒体专有组件，仍含 meta-qcom-realtime 的 RT 内核）。
- 如需构建 multimedia-image：按 build guide Section 3.3 配置 `~/.netrc` 文件（需 QSC CLI 登录和 PAT token）。

### 通用 fetcher 错误
检查代理设置，确认 git/curl 能正常访问外网。

### Docker 容器无法访问宿主机代理
1. 确保宿主机代理监听 `0.0.0.0` 而非 `127.0.0.1`
2. 验证容器内 `ip route | awk '/^default/ {print $3}'` 能返回宿主机 IP
3. 手动指定：`PROXY_HOST=10.0.0.1 source proxy.sh`

### Docker 容器内 Permission denied
容器内 UID 与宿主机文件 owner UID 不匹配时出现。
**修复**：
```bash
# 在宿主机执行，使 workspace 全员可写
chmod -R 777 build-qcom-wayland sstate-cache downloads 2>/dev/null
```
**预防**：首次进入容器时，先删除 build 目录后在容器内重建：
```bash
# 容器内
rm -rf /work/build-qcom-wayland
mkdir -p /work/build-qcom-wayland
```
然后用 6.6 节重新 source 和 bitbake。

---

## 9. 构建结果（2026-05-18）

`qcom-minimal-image` 构建成功。关键产物：

| 文件 | 大小 | 说明 |
|------|------|------|
| `qcom-minimal-image/` | 1.3 GB | 可刷机的完整镜像目录 |
| `.rootfs.ext4` | 1.6 GB | EXT4 rootfs 镜像 |
| `.rootfs.ota-ext4` | 1.5 GB | OTA 用 EXT4 镜像 |
| `.rootfs.ota.tar.xz` | 156 MB | OTA tarball |
| `.rootfs.ostree.tar.bz2` | 275 MB | OSTree tarball |
| `.rootfs-dbg.tar.bz2` | 1.1 GB | Debug 符号包 |

镜像位置：
```
build-qcom-wayland/tmp-glibc/deploy/images/qcs6490-rb3gen2-vision-kit/
```

## 10. Dovetail + Xenomai Cobalt 内核（2026-05-21 更新）

Yocto 构建产出的是 `PREEMPT_RT` 内核（通过 meta-qcom-realtime）。Dovetail + Xenomai Cobalt 内核采用独立编译方式，无需 Yocto 重构建。

### 10.1 独立补丁方案（推荐）

提供单一 `patch -p1` 文件，应用到 QCOM 内核源码树（`kernel.qclinux.1.0.r1-rel`，Linux 6.6.119）即可获得完整的 Dovetail + Xenomai Cobalt 内核。无需 `prepare-kernel.sh`，无需 Xenomai 源码树。

**交付物**（位于 xenomai 仓库）：

| 文件 | 大小 | 说明 |
|------|------|------|
| `build-artifacts/dovetail-xenomai-combined.patch` | 8.7 MB | 178 个补丁合并 — Dovetail IRQ pipeline + Xenomai Cobalt |
| `build-artifacts/rb3gen2/initrd.img.gz` | 1.2 MB | 预构建 initramfs（OSTree 感知） |
| `build-artifacts/rb3gen2/kernel-config` | 8.7 KB | 验证过的内核 .config |
| `build-artifacts/rb3gen2/rebuild-initrd.sh` | — | 从源码重建 initrd |

### 10.2 应用补丁并编译

```bash
cd qcom
git checkout kernel.qclinux.1.0.r1-rel
git checkout -b dovetail-xenomai

# 方式 A: 逐补丁 git am（需要 178 个独立补丁）
cd patches-deliverable/0521
for p in *.patch; do git am --3way "$p" || break; done

# 方式 B: 单一 combined patch（用于客户交付）
patch -p1 < build-artifacts/dovetail-xenomai-combined.patch
# ⚠️ 必须用 patch -p1，不能用 git apply（后者会静默跳过 symlink→file 变更）
```

### 10.3 编译内核

```bash
cd qcom
cp ../build-artifacts/rb3gen2/kernel-config .config

# 确保关键选项
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
./scripts/config --disable CONFIG_QCOM_WDT        # 必须禁用
./scripts/config --disable CONFIG_QCOM_WDT_CORE   # 必须禁用
./scripts/config --set-str CONFIG_INITRAMFS_SOURCE "$(pwd)/../build-artifacts/rb3gen2/initramfs"
./scripts/config --enable CONFIG_BLK_DEV_INITRD

make ARCH=arm64 olddefconfig
make -j8 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
# 产物: arch/arm64/boot/Image
```

编译后验证内核版本字符串包含 `DOVETAIL`：
```bash
strings arch/arm64/boot/Image | grep "Linux version"
# → Linux version 6.6.119-... (SMP PREEMPT DOVETAIL)
```

### 10.4 部署到板子

参考详细文档：`notes/boardcontrol/qcom-kernel-build-and-deploy.md`

简要流程：
```bash
# 推送内核 + initrd 到板子 tmpfs
adb push arch/arm64/boot/Image /var/volatile/new-image
adb push ../build-artifacts/rb3gen2/initrd.img.gz /var/volatile/new-initrd

# 写入 ESP（vfat 不可靠用 adb push，必须 mount → cp → sync → umount）
adb shell "
mount /dev/sda1 /mnt
cp /var/volatile/new-image /mnt/ostree/poky-<hash>/vmlinuz-6.6.119-...
cp /var/volatile/new-initrd /mnt/ostree/poky-<hash>/initramfs-6.6.119-...img
sync && umount /mnt
"
adb reboot
```

### 10.5 已知问题

| 问题 | 说明 |
|------|------|
| QCOM WDT 必须禁用 | `bark_time=11s`，不 pet 就复位板子 |
| `patch -p1` vs `git apply` | `git apply` 对 symlink→file typechange 静默跳过，必须用 `patch -p1` |
| `CONFIG_INITRAMFS_SOURCE` 可能被 make 清空 | 编译后必须 `grep CONFIG_INITRAMFS_SOURCE .config` 验证 |
| ESP vfat 写入不可靠 | 必须 `mount → cp → sync → umount`，不能用 `adb push` 直接写入 |

### 10.6 相关文档

| 文档 | 内容 |
|------|------|
| `notes/boardcontrol/standalone-patch-guide.md` | 独立补丁创建与客户交付指南 |
| `notes/boardcontrol/qcom-kernel-build-and-deploy.md` | 内核编译、部署、恢复的详细步骤 |
| `notes/boardcontrol/dovetail-xenomai-integration.md` | Dovetail + Xenomai Cobalt 集成执行日志 |
| `build-artifacts/rb3gen2/README.md` | RB3 Gen2 构建产物说明 |
| `patches-deliverable/0521/README.md` | 0521 补丁集说明 |

## 11. 后续计划

- [x] `qcom-minimal-image` 编译通过（Yocto）
- [x] Dovetail + Xenomai Cobalt 内核在 RB3 Gen2 Vision Kit 上启动通过（2026-05-21）
- [x] 独立 combined patch 交付客户（2026-05-21）
- [x] Latency 验证: ~20 µs（2026-05-21）
- [ ] QCOM Yocto layer 化（meta-qcom-xenomai） — 将独立补丁方案集成进 Yocto 构建流程
- [ ] Xenomai 用户态（libcobalt, latency, etc.）集成到 Yocto rootfs

---

*最后更新: 2026-05-22*
*基于: QCOM Linux Build Guide (80-80022-254 AC) + meta-qcom-realtime README*
