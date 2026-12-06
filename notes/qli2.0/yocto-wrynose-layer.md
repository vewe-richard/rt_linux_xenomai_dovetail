# meta-qcom-xenomai — wrynose（QLI 2.0）层移植记录

> 日期：2026-12-06
>
> 仓库：`meta-qcom-xenomai`（本地克隆），分支 **`wrynose`**，提交 `925ffab`。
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
git checkout -b wrynose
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
| 1 | 旧 6.6 recipe 在 2.0 里 `require` 不存在的文件 | 在 wrynose 分支删除 |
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
