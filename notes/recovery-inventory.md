# 源码树恢复清单（2026-11-30）

> 背景：为腾出磁盘空间，项目根目录下的三个上游源码树和 `qcom-build/` 被删除。
> 本文件记录被删内容、精确版本、恢复命令与验证方法，供手动恢复时参考。

## 0. 一句话结论

丢失的是三个**可以从上游重新拉取**的源码树：

```
linux-dovetail/    (Dovetail 补丁来源)
qcom/              (Qualcomm 6.6.119 目标内核)
xenomai/           (Xenomai 3.3.x 用户态 + Cobalt 内核驱动)
```

交付物本身全部幸存：`meta-qcom-xenomai/`、`patches-dovetail/`、`patches-deliverable/`、
`build-artifacts/`、`notes/`。**不需要从备份恢复任何交付内容。**

## 1. 被删内容与判断依据

判断依据：`.gitignore` 条目、`CLAUDE.md` 的目录规划、各阶段笔记中的路径引用，
以及历史提交 `fea8a6c^:documents/repo-sync.md` 中记录的原始克隆命令。

| 路径 | 依据 | 状态 |
|------|------|------|
| `linux-dovetail/` | `.gitignore`、`notes/step0`、`notes/step1` 引用 | ❌ 已删，可重新 clone |
| `qcom/` | `.gitignore`、`notes/boardcontrol/qcom-kernel-build-and-deploy.md` 引用 | ❌ 已删，可重新 clone |
| `xenomai/` | `.gitignore`、`notes/step0/NOTES-step0-validate.md` 引用 | ❌ 已删，可重新 clone |
| `qcom-build/` | `git status` 曾显示 2 个跟踪文件被删 | ⚠️ 目录已删；2 个文件已用 `git restore` 恢复 |
| `documents/repo-sync.md` | commit `fea8a6c` 中删除 | ⚠️ 历史中可取回（可选） |
| `build/` | `CLAUDE.md` 标记为 `[future]`，无实际痕迹 | 应从未存在 |

如果当时在 `qcom-build/` 内跑过完整 Yocto 构建，`build-qcom-wayland/`、`downloads/` 等
未跟踪产物无法从 git 恢复。但 Phase 0 记录表明实际构建在 rb3dev 的 `~/xenomai-test/` 完成，
笔记本上大概率只有 `BUILD-GUIDE.md` 和 `proxy.sh` 两个文件。

## 2. 幸存的不可再生资产

这些不需要恢复，也不应再删：

| 路径 | 大小（约） | 内容 |
|------|-----------|------|
| `patches-dovetail/` | 2.5M | 171 个 Dovetail commit patch + 8 个 merge ref + 1 个 combined diff，共 180 个文件 |
| `patches-deliverable/0515~0521/` | 16M | 历次交付补丁集（174 / 175 / 176 / 178 个） |
| `build-artifacts/dovetail-xenomai-combined.patch` | 9M | 客户可直接 `patch -p1` 的合并补丁 |
| `build-artifacts/rb3gen2/` | 6M | initrd、busybox、initramfs 源码、`kernel-config`、重建脚本 |
| `meta-qcom-xenomai/` | 5.4M | 最终交付的 Yocto 层 v0.3（本地克隆） |
| `notes/` | 1M | 全部分析与操作笔记 |
| `documents/` | 7.2M | 构建文档与 QCOM 原始 PDF |
| `demo/`、`arm64-vm/` | < 1M | RTDM demo、QEMU 测试脚本 |

## 3. 恢复前准备

```bash
cd ~/work/2026/xenomai

# Laptop 需要代理；RB3 server 不需要
export http_proxy="http://127.0.0.1:12334"
export https_proxy="http://127.0.0.1:12334"
export HTTP_PROXY="$http_proxy"
export HTTPS_PROXY="$https_proxy"
```

> 下面的命令使用 `--filter=blob:none --no-checkout --depth=1` 控制下载量，然后按
> **精确 commit** 取树。GitLab 系（gitlab.com、git.codelinaro.org）支持这种用法。
> 如果服务器拒绝按 SHA fetch，见第 6 节的回退方案。

## 4. 恢复三个源码树

### 4.1 linux-dovetail

- 上游：`https://gitlab.com/Xenomai/linux-dovetail.git`
- 分支：`v6.6.y-dovetail`
- 项目使用的 HEAD：`8e9ce988b9b4b94cf7e7286c2342c0398209f753`
- 基线（6.6.69）：`a30cd70ab75aa6b7ee880b6ec2ecc492faf205b2`

```bash
git clone --filter=blob:none --no-checkout --depth=1 \
  -b v6.6.y-dovetail \
  https://gitlab.com/Xenomai/linux-dovetail.git linux-dovetail

git -C linux-dovetail fetch --depth=1 origin \
  8e9ce988b9b4b94cf7e7286c2342c0398209f753

git -C linux-dovetail checkout \
  8e9ce988b9b4b94cf7e7286c2342c0398209f753
```

`patches-dovetail/` 已经是从 `a30cd70ab75a..8e9ce988b9b4` 生成的补丁系列，
因此恢复这棵树主要用于**参考和 diff**，不是重新生成补丁的必要条件。

### 4.2 qcom（Qualcomm 下游内核 6.6.119）

- 上游：`https://git.codelinaro.org/clo/la/kernel/qcom.git`
- 分支：`kernel.qclinux.1.0.r1-rel`
- QLI 1.8 对应 commit：`380a343250d3d41060b08349562c73aa078e4901`
- 来源：`meta-qcom-hwe` 的 `linux-qcom-custom_6.6.bb` 中 `SRCREV`
  （manifest `qcom-6.6.119-QLI.1.8-Ver.1.1.xml` 同名版本）

```bash
git clone --filter=blob:none --no-checkout --depth=1 \
  -b kernel.qclinux.1.0.r1-rel \
  https://git.codelinaro.org/clo/la/kernel/qcom.git qcom

git -C qcom fetch --depth=1 origin \
  380a343250d3d41060b08349562c73aa078e4901

git -C qcom checkout \
  380a343250d3d41060b08349562c73aa078e4901
```

注意：上游分支 tip 已经前移（2026-11 时为 `af4f54f2...`），所以**不要直接 checkout
分支 tip**，否则就不是 QLI 1.8 的内核基线了。

### 4.3 xenomai（3.3.x 用户态 + Cobalt）

- 上游：`https://gitlab.com/Xenomai/xenomai3/xenomai.git`
- 分支：`stable/v3.3.x`
- 交付 recipe 锁定的 SRCREV：`849f77a158ee82df6e75b3120fb3786b354edcbf`
- 当前分支 tip 与 SRCREV 相同，因此 `--depth=1` 克隆即为所需版本（2026-11-30 验证）

```bash
git clone --depth=1 -b stable/v3.3.x \
  https://gitlab.com/Xenomai/xenomai3/xenomai.git xenomai

git -C xenomai log -1 --format='%H'
# 期望：849f77a158ee82df6e75b3120fb3786b354edcbf
```

### 4.4 meta-qcom-realtime（本地已有，可选）

本地 `meta-qcom-realtime/` 仍在，分支 `scarthgap`，HEAD `edd8a59`。
如果丢失，可重新克隆：

```bash
git clone -b scarthgap \
  https://github.com/qualcomm-linux/meta-qcom-realtime.git meta-qcom-realtime
```

Phase 0 笔记里提到的 `qcom-6.6.119-QLI.1.8-Ver.1.1_realtime-linux-1.1` 分支
在当前公开上游已不可见（只有 `scarthgap`）；如需该版本，从 rb3dev 的
`~/xenomai-test/layers/` 或 Yocto 构建产物中找。

### 4.5 小文件

`qcom-build/` 的两个跟踪文件已恢复；若再次丢失：

```bash
git restore qcom-build
# → qcom-build/BUILD-GUIDE.md
# → qcom-build/proxy.sh
```

`documents/repo-sync.md`（历史版本，含原始克隆命令）可选恢复：

```bash
git show fea8a6c^:documents/repo-sync.md > documents/repo-sync.md
```

## 5. 恢复后验证

```bash
cd ~/work/2026/xenomai

for d in linux-dovetail qcom xenomai meta-qcom-realtime; do
  printf '%-20s ' "$d"
  git -C "$d" log -1 --format='%h %ad %s' --date=short
done
```

期望结果：

| 目录 | commit | 说明 |
|------|--------|------|
| `linux-dovetail` | `8e9ce988` (2025-01-13) | arm64: dovetail: fix some fault exit paths |
| `qcom` | `380a3432` (2026-03-17) | Merge ... remoteproc: qcom: pas ... |
| `xenomai` | `849f77a1` | stable/v3.3.x tip = 交付 SRCREV |
| `meta-qcom-realtime` | `edd8a59` | scarthgap |

补丁与交付物完整性：

```bash
ls patches-dovetail/*.patch | wc -l
# 期望：180（171 个 commit patch + 8 个 merge ref + 1 个 combined diff）

for d in patches-deliverable/*/; do
  printf '%s: %s\n' "$d" "$(ls "$d"/*.patch 2>/dev/null | wc -l)"
done
# 期望：0515=174, 0516=175, 0517=176, 0521=178

ls -l build-artifacts/dovetail-xenomai-combined.patch
ls -l build-artifacts/rb3gen2/kernel-config
```

如需编译冒烟测试（可选，耗磁盘和时间）：

```bash
cd qcom
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make -j$(nproc) ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
```

## 6. 按 SHA fetch 失败时的回退方案

某些服务器会拒绝 `fetch <sha>`。改用「加深浅克隆，直到目标 commit 可见」：

```bash
# linux-dovetail
git clone --depth=200 -b v6.6.y-dovetail \
  https://gitlab.com/Xenomai/linux-dovetail.git linux-dovetail
cd linux-dovetail
until git cat-file -e 8e9ce988b9b4b94cf7e7286c2342c0398209f753^{commit} 2>/dev/null; do
  git fetch --deepen=200 origin v6.6.y-dovetail
done
git checkout 8e9ce988b9b4b94cf7e7286c2342c0398209f753
```

```bash
# qcom
git clone --depth=100 -b kernel.qclinux.1.0.r1-rel \
  https://git.codelinaro.org/clo/la/kernel/qcom.git qcom
cd qcom
until git cat-file -e 380a343250d3d41060b08349562c73aa078e4901^{commit} 2>/dev/null; do
  git fetch --deepen=100 origin kernel.qclinux.1.0.r1-rel
done
git checkout 380a343250d3d41060b08349562c73aa078e4901
```

如果连 `--filter=blob:none` 也不支持，去掉该参数即可（下载量会大很多）。

## 7. 替代恢复源：RB3 server

服务器上的副本可能仍然完整，`rsync` 通常比重新 clone 快：

```bash
ssh -p 5522 rb3@45.80.139.198 \
  'ls -la /home/rb3/work/2026/xenomai/; ls -la /home/rb3/xenomai-test/layers/ 2>/dev/null'

rsync -avz -e "ssh -p 5522" \
  rb3@45.80.139.198:/home/rb3/work/2026/xenomai/linux-dovetail/ ./linux-dovetail/
rsync -avz -e "ssh -p 5522" \
  rb3@45.80.139.198:/home/rb3/work/2026/xenomai/qcom/ ./qcom/
rsync -avz -e "ssh -p 5522" \
  rb3@45.80.139.198:/home/rb3/work/2026/xenomai/xenomai/ ./xenomai/
```

> 2026-11-30 检查时服务器不可达（`No route to host`）。恢复前先确认服务器上的
> commit 与第 5 节一致，避免同步到不同状态的工作树。

## 8. 无法恢复 / 不需要恢复

- **无法恢复**：被删目录内的未跟踪文件（临时 `.config`、构建中间产物、随手实验）。
  关键配置已保存在 `build-artifacts/rb3gen2/kernel-config`，initramfs 源码也在
  `build-artifacts/rb3gen2/initramfs/`。
- **回收站无项目文件**：说明是 `rm` 删除而非 GUI 删除。ext4 文件级恢复
  （extundelete / TestDisk）成本高、成功率低，不建议；重新 clone 更可靠。
- **不需要恢复**：`build/` 从未存在；`qcom-build/` 的 Yocto 构建产物可在 rb3dev 重建。

## 9. 磁盘参考

2026-11-30 清理后：`/` 有 **48G 空闲（79% 已用）**，足够恢复。

粗略占用：

| 目录 | checkout 后估计 |
|------|----------------|
| `linux-dovetail/` | 1.5–2G |
| `qcom/` | 2–3G |
| `xenomai/` | 200–400M |

如果空间再次紧张，优先保留第 2 节的交付资产，源码树随时可按本文件重建。
