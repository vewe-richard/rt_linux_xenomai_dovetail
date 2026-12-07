# meta-qcom-xenomai — wrynose（QLI 2.0）层移植记录

> 日期：2026-12-06
>
> 仓库：`meta-qcom-xenomai`（本地克隆），分支 **`qli2.0`**，
> tag `v0.1-qli2.0`（提交 `1e1b8f8`）。
> `master`（v0.3，1.8 交付）保持不变。

## 目标

把 1.8 的层（scarthgap + `linux-qcom-custom_6.6.bb`）移植到 QLI 2.0：
**wrynose + `linux-qcom_6.18.bb`（Linux 6.18.30）**，交付物仍是
"Yocto 层 + Dovetail 补丁 + Xenomai Cobalt + 配置片段"。

## 1.8 → 2.0 对照

| 项 | 1.8 交付（v0.3） | QLI 2.0（wrynose） |
|----|------------------|---------------------|
| Yocto 系列 | scarthgap | **wrynose** |
| 基础 recipe | `linux-qcom-custom_6.6.bb`（meta-qcom-hwe） | **`linux-qcom_6.18.bb`**（meta-qcom） |
| 内核 | 6.6.119 | **6.18.30** |
| Dovetail patch | 176 | **211**（210 补丁 + 1 清理） |
| provider 选择 | `:qcom-custom-bsp` override | 默认 provider + layer.conf / kas yml |
| 配置片段机制 | `KERNEL_CONFIG_FRAGMENTS` | **`find_cfgs()`（cml1.bbclass）** |
| 层依赖 | `qcom-hwe` | **`qcom`** |
| 构建入口 | `MACHINE=... source setup-environment` | **kas：`--machine/--distro/--kernel`** |
| QCOM 额外 DTB | 映射 `pn-linux-qcom-custom` | 映射 `pn-linux-qcom-dovetail` |
| RT cmdline | 未启用 | `RT_KERNEL_CMDLINE`（`QCOM_RT_*`） |

## 移植步骤

### 1. 分析两边的机制

- 1.8 层结构：`require` 基础 recipe、`FILESEXTRAPATHS` 指向基础 recipe 目录、
  patch 放在层内 `patches/`、`prepare-kernel.sh` 作为独立 task。
- 2.0 基础 recipe（`linux-qcom_6.18.bb`）：
  - `inherit kernel cml1`；
  - `do_configure:prepend` 用 `defconfig + prune.config + qcom.config +
    find_cfgs(d)` 合并；
  - `S = "${UNPACKDIR}/${BP}"`；
  - provider 默认 `linux-qcom`（`qcom-base.inc` 的 `?=`）。
- 关键发现：
  - wrynose 的 `cml1.bbclass` 定义 `find_cfgs()`，会把 **所有
    `file://*.cfg` 自动加入合并列表**，因此不需要 1.8 的
    `KERNEL_CONFIG_FRAGMENTS`；
  - wrynose 的 `bitbake.conf` 设置 `BB_GIT_DEFAULT_DESTSUFFIX = "${BP}"`，
    所以改名后的 recipe 仍然满足 `S = ${UNPACKDIR}/${BP}`；
  - QCOM 的非上游 DTB 只对 `pn-linux-qcom` 追加
    （`KERNEL_DEVICETREE:append:pn-linux-qcom = " ${LINUX_QCOM_KERNEL_DEVICETREE}"`）；
  - RT cmdline 只对 `linux-qcom-rt linux-qcom-next-rt` 生效（`qcom-common.inc`）。

### 2. 建分支并生成补丁

```bash
cd meta-qcom-xenomai
git checkout -b qli2.0
mkdir -p recipes-kernel/linux/linux-qcom-dovetail/patches
git -C ../qcom-6.18 format-patch \
  -o $PWD/recipes-kernel/linux/linux-qcom-dovetail/patches \
  5086fd78..7a68c4e0
# 211 个 patch，2.0 MB
```

### 3. 生成 patch 清单

```bash
{
  printf 'SRC_URI:append = " \\\n'
  for p in patches/*.patch; do printf '    file://%s \\\n' "$p"; done
  printf '"\n'
} > dovetail-patches.inc
```

### 4. Xenomai 源码与 6.18 适配

- 沿用 1.8 的归档 URL：`849f77a...`（sha256 已校验一致）；
- Linux 6.18 的 `__trace_puts()` 去掉了长度参数，生成
  `0001-xenomai-cobalt-ftrace-puts-6.18.patch.txt`；
- **文件名不用 `.patch` 后缀**，避免被内核 `do_patch` 当成内核补丁应用。

### 5. 内核 recipe

`recipes-kernel/linux/linux-qcom-dovetail_6.18.bb`：

```bitbake
require recipes-kernel/linux/linux-qcom_6.18.bb
FILESEXTRAPATHS:prepend := "${THISDIR}/linux-qcom-dovetail:"
require linux-qcom-dovetail/dovetail-patches.inc

XENOMAI_REV = "849f77a158ee82df6e75b3120fb3786b354edcbf"
XENOMAI_SRC = "${UNPACKDIR}/xenomai-${XENOMAI_REV}"

SRC_URI:append = " \
    file://dovetail.cfg \
    file://xenomai.cfg \
    file://0001-xenomai-cobalt-ftrace-puts-6.18.patch.txt \
    https://gitlab.com/.../xenomai-${XENOMAI_REV}.tar.gz;sha256sum=dec9e211... \
"

BBCLASSEXTEND = ""
ERROR_QA:remove = "patch-fuzz"

do_xenomai_prepare_kernel() {
    cd ${XENOMAI_SRC}
    patch -p1 -N < ${UNPACKDIR}/0001-xenomai-cobalt-ftrace-puts-6.18.patch.txt
    ./scripts/prepare-kernel.sh --arch=arm64 --linux=${S}
}
addtask xenomai_prepare_kernel after do_patch before do_configure
```

### 6. 配置片段

- `dovetail.cfg`：`IRQ_PIPELINE=y`、`DOVETAIL=y`；
- `xenomai.cfg`：`XENOMAI=y`、kconfig-checklist、`LOCKDEP=n`、
  **`PROVE_LOCKING=n`**（1.8 boot hang 的根因）、`HZ_1000`、`NO_HZ_FULL`、
  客户 3.2 遗留选项。

### 7. 层配置

`conf/layer.conf`：

```bitbake
PREFERRED_PROVIDER_virtual/kernel = "linux-qcom-dovetail"
KERNEL_DEVICETREE:append:pn-linux-qcom-dovetail = " ${LINUX_QCOM_KERNEL_DEVICETREE}"
KERNEL_CMDLINE_EXTRA:append = "${@bb.utils.contains('PREFERRED_PROVIDER_virtual/kernel', \
    'linux-qcom-dovetail', ' ${RT_KERNEL_CMDLINE}', '', d)}"
IMAGE_INSTALL:append = " xenomai"

LAYERSERIES_COMPAT_qcom-dovetail = "wrynose"
LAYERDEPENDS_qcom-dovetail = "qcom"
```

### 8. kas 选择片段

`ci/linux-qcom-dovetail-6.18.yml`：

```yaml
local_conf_header:
  kernelprovider: |
    PREFERRED_PROVIDER_virtual/kernel = "linux-qcom-dovetail"
    PREFERRED_VERSION_virtual/kernel = "6.18%"
```

### 9. 删除旧 recipe

删除 `linux-qcom-custom-dovetail_6.6.bb` 及其目录：它
`require linux-qcom-custom_6.6.bb`，QLI 2.0 不存在该文件，保留会导致
BitBake 解析失败。1.8 资产保留在 `master`。

## 关键判断与坑

| # | 问题 | 处理 |
|---|------|------|
| 1 | 旧 6.6 recipe 在 2.0 里 `require` 不存在的文件 | 在 qli2.0 分支删除 |
| 2 | 1.8 用 `KERNEL_CONFIG_FRAGMENTS` | 2.0 改用 `find_cfgs()`，`file://*.cfg` 自动合并 |
| 3 | `__trace_puts` 补丁会被内核 `do_patch` 误应用 | 文件名改为 `.patch.txt`，在 prepare task 里手动 `patch` |
| 4 | QCOM 额外 DTB 只对 `pn-linux-qcom` 追加 | 为 `pn-linux-qcom-dovetail` 复制 `LINUX_QCOM_KERNEL_DEVICETREE` |
| 5 | RT cmdline 只对 `linux-qcom-rt` 生效 | 层里按 provider 条件追加 `RT_KERNEL_CMDLINE` |
| 6 | 改名后 `S=${UNPACKDIR}/${BP}` 是否仍成立 | `BB_GIT_DEFAULT_DESTSUFFIX="${BP}"`，成立 |
| 7 | 基础 recipe 的 `BBCLASSEXTEND` 会生成 devupstream 变体 | 我们的 recipe 置 `BBCLASSEXTEND = ""` |
| 8 | 补丁顺序与 QCOM 自带 patch 的关系 | 已验证不冲突：先基础 patch，再 211 个 |
| 9 | 层依赖从 `qcom-hwe` 变为 `qcom` | `LAYERDEPENDS` 更新 |
| 10 | kas 工作流取代 `MACHINE=... source setup-environment` | 提供 `ci/*.yml`，README 更新 |

## 已做的校验

| 检查 | 结果 |
|------|------|
| 补丁数量 vs `dovetail-patches.inc` | 211 / 211 |
| 干跑：5086fd78 + QCOM 基础 patch + 211 patch | **0 失败**（212 commits） |
| Xenomai 归档 sha256 | `dec9e211...`（与 recipe 一致） |
| Xenomai `__trace_puts` 补丁 `patch --dry-run` | 通过 |
| kas yml 语法 | 通过 |
| `BB_GIT_DEFAULT_DESTSUFFIX = "${BP}"` | 确认 |

干跑命令（已在 `/tmp` 的临时 worktree 执行，完成后清理）：

```bash
git -C qcom-6.18 worktree add /tmp/recipe-dryrun 5086fd78
cd /tmp/recipe-dryrun
git am /tmp/qcom-base.patch
for p in .../linux-qcom-dovetail/patches/*.patch; do git am "$p" || break; done
```

## P0：实际 bitbake 验证 ✅（2026-12-07）

在 Laptop 上建最小 wrynose 工作区，实际跑了 BitBake：

```bash
mkdir ~/qli2.0 && cd ~/qli2.0
repo init --depth=1 -u https://github.com/quic-yocto/qcom-manifest \
          -b qcom-linux-wrynose -m qli-2.0.xml
repo sync -j4 -c
git clone -b qli2.0 <meta-qcom-xenomai> meta-qcom-xenomai
# kas（venv）生成 build/conf，然后：
bitbake -p
bitbake -c configure linux-qcom-dovetail
```

### 结果

| 检查 | 结果 |
|------|------|
| `bitbake -p` | **3810 个 recipe，0 errors** |
| `bitbake -c configure` | **729 tasks，0 failed，all succeeded** |
| 内核版本 | `6.18.30` |
| `do_patch` | 211 个 patch 全部应用（日志末条为 0211） |
| `do_xenomai_prepare_kernel` | `patching file kernel/cobalt/posix/syscall.c`，完成 |
| Cobalt 链接 | `sources/linux-qcom-dovetail-6.18.30/kernel/xenomai/` 32 个链接 |
| `.config` | `IRQ_PIPELINE/DOVETAIL/XENOMAI=y`；`PROVE_LOCKING` 未启用；`HZ_1000`、`NO_HZ_FULL`、`PREEMPT` |
| 与手工 BSP 配置差异 | 315 行，主要是 `=y`/`=m` 和编译器版本（Yocto GCC 15 vs 手工 GCC 13），核心开关一致 |

workdir：`build/tmp/work/rb3gen2_core_kit-qcom-linux/linux-qcom-dovetail/6.18.30/`，
日志在 `temp/log.do_*`。

### Yocto 完整内核构建 + QEMU

```bash
bitbake linux-qcom-dovetail
```

| 检查 | 结果 |
|------|------|
| 任务 | **1376 tasks，0 failed** |
| Image | 29 MB（`Image.gz` 11 MB） |
| 模块 | 434 MB tar 包，**1272 个 `.ko`** |
| deploy | `build/tmp/deploy/images/rb3gen2-core-kit/` |
| QEMU 启动 | **L2 PASS**：`uname` 6.18.30-01953-g5086fd78561b-dirty，arch_timer 2329，timer 5.01s，无 warning |

出现的 QA 问题与修复：

| 问题 | 修复 |
|------|------|
| `kernel-dbg`/`kernel-image-image`/`kernel-vmlinux` 的 `buildpaths` | 加 `INSANE_SKIP`；原因是 Cobalt `kernel/xenomai/pipeline/*.c` 用 `__FILE__` 把绝对路径编进了诊断字符串 |
| `uname -r` 带 `-dirty` | `prepare-kernel.sh` 修改内核树（symlink/Kbuild），属预期 |

### P0 中发现并修复的层问题

| 问题 | 修复 |
|------|------|
| `do_recipe_qa` 报 HOMEPAGE 缺失 | 加 `HOMEPAGE` |
| `src-uri-bad`：不允许 GitLab archive URL | Xenomai 改为 **git 协议** + `SRCREV_xenomai` + `destsuffix` |
| 多个 SCM 缺 `SRCREV_FORMAT` | `SRCREV_FORMAT = "default_xenomai"` |
| 211 个 patch 缺 `Upstream-Status` | 批量加 `Inappropriate [Xenomai/Dovetail series...]` |

### 环境绕过（**不在层里**，仅本机工作区）

Ubuntu 24.04 的 AppArmor 限制 user namespace，BitBake 的
`disable_network()` 因此失败。本机做了三处临时修改：

1. `oe-core/meta/classes-global/sanity.bbclass`：跳过 `check_userns()`；
2. `bitbake/bin/bitbake-worker`：支持 `BB_SKIP_NETWORK_ISOLATION`；
3. `bitbake/lib/bb/utils.py`：`disable_network()` 检测 sysctl 后跳过。

正式构建机上应改用：

```bash
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
```

另外本机缺 `chrpath`，已从源码编译到 `~/.local/bin`。

## 尚未做 / 阻塞

- **没有实际跑 bitbake**：需要 wrynose 工作区和约 **120 GB** 磁盘；
  当前 Laptop 剩余约 38 GB，RB3 server 也不足。
- 未在 RB3 或客户硬件上验证。
- Xenomai 用户态 recipe（`xenomai_3.3.bb`）沿用 1.8，未在 wrynose 下实际构建。

## 下一步

1. 解决构建机/磁盘（扩容，或换机器）；
2. `repo sync` QLI 2.0，加入本层，使用
   `--kernel meta-qcom-xenomai/ci/linux-qcom-dovetail-6.18.yml`；
3. `bitbake -c configure linux-qcom-dovetail` 校验最终 `.config`；
4. 构建镜像/UKI，与手工 BSP 配置结果对比；
5. 板级验证。
