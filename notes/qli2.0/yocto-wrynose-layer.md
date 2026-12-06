# meta-qcom-xenomai — wrynose（QLI 2.0）层移植

> 日期：2026-12-06
>
> 仓库：`meta-qcom-xenomai`（本地克隆），分支 **`wrynose`**，提交 `925ffab`。
> `master`（v0.3，1.8 交付）保持不变。

## 目标

把 1.8 的层（scarthgap + `linux-qcom-custom_6.6.bb`）移植到 QLI 2.0：
**wrynose + `linux-qcom_6.18.bb`（Linux 6.18.30）**。

## 设计

### 内核 recipe

`recipes-kernel/linux/linux-qcom-dovetail_6.18.bb`：

```bitbake
require recipes-kernel/linux/linux-qcom_6.18.bb
FILESEXTRAPATHS:prepend := "${THISDIR}/linux-qcom-dovetail:"
require linux-qcom-dovetail/dovetail-patches.inc
```

- 复用 QCOM 基础 recipe 的 git 源、SRCREV、defconfig/merge 逻辑和
  `do_configure:prepend`；
- 追加 211 个 Dovetail patch（从 `qcom-6.18` 的 `5086fd78..7a68c4e0`
  生成，包含 QCOM 冲突解决）；
- 追加 `dovetail.cfg`、`xenomai.cfg`。wrynose 的 `cml1.bbclass` 自带
  `find_cfgs()`，所有 `file://*.cfg` 会被自动合并，无需 1.8 的
  `KERNEL_CONFIG_FRAGMENTS`；
- 拉取 Xenomai 3.3.3 归档，应用 Linux 6.18 的 `__trace_puts()` 适配补丁
  （文件名用 `.patch.txt`，避免被内核 `do_patch` 误应用），然后执行
  `prepare-kernel.sh --arch=arm64`；
- `addtask xenomai_prepare_kernel after do_patch before do_configure`；
- `BBCLASSEXTEND = ""` 避免继承基础 recipe 的 devupstream 变体。

### 层配置

`conf/layer.conf`：

- `PREFERRED_PROVIDER_virtual/kernel = "linux-qcom-dovetail"`；
- `KERNEL_DEVICETREE:append:pn-linux-qcom-dovetail = " ${LINUX_QCOM_KERNEL_DEVICETREE}"`
  （QCOM 的非上游 DTB 只对 `pn-linux-qcom` 追加，需为我们的 PN 复制一份）；
- `KERNEL_CMDLINE_EXTRA` 追加 `${RT_KERNEL_CMDLINE}`（isolcpus、irqaffinity、
  rcu_nocbs、cpuidle.off、efi=runtime；参数来自 machine 的 `QCOM_RT_*`）；
- `LAYERSERIES_COMPAT` 改为 **wrynose**，`LAYERDEPENDS` 改为 **qcom**；
- `IMAGE_INSTALL:append = " xenomai"`。

### kas 选择片段

`ci/linux-qcom-dovetail-6.18.yml`（模仿 QCOM 的 `linux-qcom-rt-6.18.yml`）：

```yaml
local_conf_header:
  kernelprovider: |
    PREFERRED_PROVIDER_virtual/kernel = "linux-qcom-dovetail"
    PREFERRED_VERSION_virtual/kernel = "6.18%"
```

### 移除旧 recipe

wrynose 分支上删除了 `linux-qcom-custom-dovetail_6.6.bb` 及其目录。
原因：它 `require linux-qcom-custom_6.6.bb`，而 QLI 2.0 没有该 recipe，
保留会导致 BitBake 解析失败。1.8 的资产保留在 `master`（v0.3）。

## 已做的校验

| 检查 | 结果 |
|------|------|
| 补丁数量 vs `dovetail-patches.inc` | 211 / 211 |
| 干跑：5086fd78 + QCOM 基础 patch + 211 个 patch | **0 失败**（212 commits） |
| Xenomai 归档 sha256 | `dec9e211...`（与 recipe 一致） |
| Xenomai `__trace_puts` 补丁 `patch --dry-run` | 通过 |
| kas yml 语法 | 通过 |
| `BB_GIT_DEFAULT_DESTSUFFIX = "${BP}"`（wrynose） | 确认，`S=${UNPACKDIR}/${BP}` 在改名后成立 |

## 尚未做

- **没有实际跑 bitbake**：需要 wrynose 工作区和约 120 GB 磁盘。
  当前 Laptop 剩余约 38 GB，RB3 server 也不足；需要先解决构建机/磁盘。
- 未在 RB3 或客户硬件上验证。
- Xenomai 用户态 recipe（`xenomai_3.3.bb`）沿用 1.8，未在 wrynose 下实际构建。

## 下一步

1. 找一台有足够磁盘的构建机（或扩容 Laptop/RB3 server）；
2. repo sync QLI 2.0（wrynose），加入本层，使用
   `--kernel meta-qcom-xenomai/ci/linux-qcom-dovetail-6.18.yml`；
3. `bitbake -c configure linux-qcom-dovetail` 校验最终 `.config`；
4. 构建镜像/UKI，与手工 BSP 配置结果对比；
5. 板级验证。
