# QLI 2.0 迁移 — 项目总览与当前状态

> 最后更新：2026-12-11
>
> **通读版（建议先看）**：[walkthrough.md](walkthrough.md) — 按"为什么 → 怎么做 →
> 得到什么 → 学到什么"讲完整条线，适合温习全局。


>
> 目标：在 QLI 2.0（QCOM 6.18.30 + Yocto wrynose）上**重建 1.8 的 Xenomai/Dovetail
> 实时方案**——以 QCOM 6.18.30 为基线，合入上游 Dovetail `v6.18.y` 补丁系列，
> 集成 Xenomai 3.3 Cobalt，交付 Yocto 层，并在客户硬件验证。

## 一句话主线

**先证明上游 Dovetail + Xenomai 在 6.18 上能用，再证明它能和 QCOM 6.18.30
拼起来并编译，最后验证拼出来的 Yocto 镜像能启动。** 三个源码树通过
`prepare-kernel.sh` 连接，每个阶段都有对应的目录和笔记。

## 三条源码树的关系

```
① Dovetail        ② Xenomai              ③ QCOM 内核
   (内核补丁)         (实时核 Cobalt)          (厂商 BSP)
   linux-dovetail    xenomai/                qcom-6.18
        └──────────────┴───────────────────────────┘
              prepare-kernel.sh 把 ② 链接进 ①/③
```

- **Dovetail**：给 Linux 打的中断管道补丁，负责 oob 实时能力；
- **Xenomai/Cobalt**：跑在管道上的实时内核，负责实时调度与 API；
- **QCOM kernel**：客户实际使用的厂商内核，负责板级驱动。

## 已完成的阶段

| # | 阶段 | 做了什么 | 结果 |
|---|------|----------|------|
| 0 | 商务铺垫 | 分析 William 邮件；自证 QLI 2.0 公开基线 | QLI 2.0 = 6.18.30 / wrynose |
| 1 | 上游 x86 QEMU 验证 | Dovetail 6.18.65 + Xenomai 3.3.3 编译、启动、latency | ✅ 启动成功；空闲 latency 3350 ns |
| 2 | 上游 arm64 交叉编译（L1） | 独立 worktree，`ARCH=arm64 -j12 Image` | ✅ 0 错误，Image 48 MB，359 个 Cobalt 符号 |
| 3 | 上游 arm64 QEMU 启动（L2） | 自写最小 initramfs，`-smp 2` 启动 | ✅ L2 PASS：SMP、timer、proxy tick、Cobalt 全正常 |
| 4 | QCOM 6.18.30 冲突探针 | 212 个 Dovetail patch 逐个 `git am --3way`，解冲突并编译 | ✅ 210 补丁提交 + 1 清理提交，11 处冲突，编译 0 错误 |
| 5 | QCOM 镜像 QEMU 启动 | 用探针产物在 QEMU virt 上启动，复用 L2 initramfs | ✅ L2 PASS：SMP 2、arch_timer 778、proxy tick 2 CPU、timer 5.01s |
| 6 | 真实 BSP 配置重编 + QEMU | 按 QLI 2.0 recipe 顺序合并 BSP 配置片段，重编 Image+modules 并启动 | ✅ 0 错误、1132 模块、L2 PASS（arch_timer 2460） |
| 7 | Yocto wrynose 层移植 | 基于 `linux-qcom_6.18.bb` 新建 dovetail recipe、211 patch、cfg、kas yml | ✅ 干跑 0 失败；sha256/补丁校验通过 |
| 8 | Yocto 镜像构建（qli2.0） | 实际 `bitbake qcom-minimal-image`，修 qps615 QA、Xenomai GCC 14 与 buildpaths | ✅ **9556/9556 成功**；rootfs 944 MB；内核 6.18.30 DOVETAIL |
| 9 | 镜像 QEMU 启动验证 | 用 virtio 启动 qcomflash rootfs，验证 Cobalt / latency | ✅ 启动成功；Cobalt 3.3.3；latency 0 overrun；见 [image-qemu-validation.md](image-qemu-validation.md) |
| 10 | GIC deferred-replay 风险分析 | 对照 1.8 patch 0176 与 6.18 上游代码；打开 `DEBUG_IRQ_PIPELINE` 重编并在 QEMU 验证 | ✅ 1.8 挂死路径已被上游重写，无需移植；见 [gic-deferred-replay-6.18-analysis.md](gic-deferred-replay-6.18-analysis.md) |

前 3 步验证"上游这条路本身通不通"；第 4 步验证"上游补丁能否与 QCOM BSP 拼起来"。

## 目录与仓库地图

| 目录 | 仓库 / 来源 | 分支 / 版本 | 当前状态 | 用途 |
|------|-------------|-------------|----------|------|
| `~/work/2026/xenomai/` | 项目笔记仓库 | `master` | 有 staged 文档/邮件；`notes/` 未提交 | 文档与笔记 |
| `qcom-6.18/` | `qualcomm-linux/kernel` | `dovetail-integration`（基线 `5086fd78`，211 commits：210 补丁 + 1 清理） | 17 个未提交改动（prepare-kernel） | **冲突探针主战场** |
| `linux-dovetail-6.18/` | Xenomai `linux-dovetail` | `v6.18.y-dovetail`（6.18.65） | 17 个未提交改动（编译产物 + 链接） | x86 验证树 |
| `linux-dovetail-6.18-arm64/` | 上面仓库的 worktree | 同一 commit | 同上 | arm64 验证树 |
| `xenomai/` | Xenomai 3.3.3 | `stable/v3.3.x` | 1 个改动：`__trace_puts` 修复 | 实时核 + prepare-kernel |
| `/tmp/patches-dovetail-6.18/` | 非仓库 | — | 212 个 patch | 探针输入 |
| `/tmp/dovetail-6.18-src/` | 临时克隆 | depth 800 | 可删 | 生成 patch |
| `/tmp/l2-initramfs/`、`/tmp/initramfs-arm64.cpio.gz` | 非仓库 | — | 重启会丢 | L2 启动 |

> `qcom-6.18`、`linux-dovetail-*`、`xenomai` 是独立的 git 仓库，
> 不是项目笔记仓库的子目录内容。

## 关键版本号

| 名称 | SHA / 值 |
|------|-----------|
| QCOM 基线 | `5086fd78561b5f1a8824806decd2e9bf2cfe3d6f`（tag `qcom-6.18.y-20260615.1`，Linux 6.18.30） |
| 集成结果 | `7a68c4e08575d6ffb4b1e427e6bfae59af801af9`（`dovetail-integration`） |
| Dovetail tip | `25788a6f4`（`refs/dovetail/v6.18.y-dovetail`） |
| Dovetail patch 基线 | `78d82960`（Linux 6.18.2） |

## 分阶段细节

### 阶段 1：上游 x86 QEMU

- 内核：`linux-dovetail-6.18/`（Dovetail 6.18.65）
- Xenomai：`xenomai/`（3.3.3）
- 启动：`qemu-system-x86_64` + 旧 Ubuntu 镜像 `image-8G.img`
- 关键适配：Linux 6.18 的 `__trace_puts()` 去掉了长度参数，修改
  `xenomai/kernel/cobalt/posix/syscall.c`
- 记录：[dovetail-6.18-qemu.md](dovetail-6.18-qemu.md)、
  [step0-x86-qemu-runbook.md](step0-x86-qemu-runbook.md)

### 阶段 2–3：上游 arm64 L1/L2

- 内核：`linux-dovetail-6.18-arm64/`（独立 worktree）
- initramfs 源码：[l2/init.c](l2/init.c)
- L2 验证：SMP 2 核、arch_timer 823 次、proxy tick 2 CPU、timer 5.01s
- 记录：[dovetail-6.18-arm64.md](dovetail-6.18-arm64.md)

### 阶段 4：QCOM 6.18.30 冲突探针

**目标**：把上游 Dovetail 的 212 个 patch 按顺序应用到 QCOM 6.18.30，
量化冲突并验证集成后的内核能编译。

**做法**：

1. **取基线**：按 tag `qcom-6.18.y-20260615.1`（SRCREV `5086fd78`）浅克隆
   QCOM 树，建分支 `dovetail-integration`。
2. **生成补丁**：从 `v6.18.y-dovetail` 以 `78d82960`（Linux 6.18.2）为基线，
   `git format-patch --first-parent --no-merges` 得到 212 个 patch。
3. **补 base blob**：浅克隆缺少 6.18.2 的历史对象，直接 `--3way` 会报
   `could not build fake ancestor`；先把 Dovetail 分支对象 fetch 进 QCOM 仓
   （`--depth=800`），让 3-way 能找到补丁的改前文件。
4. **逐个应用**：循环 `git am --3way <patch>`；成功即形成 commit，冲突则
   人工合并后 `git add` + `git am --continue`，空补丁 `git am --skip`。
   合并原则：**跟上游新结构、套 Dovetail 语义；两边并行新增则都保留**。
5. **校验**：核对提交数与 patch 数、检查缺失 subject（据此发现并补回了
   漏掉的 #180），最后编译验证。

**结果**：

- 212 个 patch → **210 个补丁提交**（另有 1 个清理提交，见完整性对比）；
- **11 处冲突**；#179 因目标函数已被 6.18.30 删除而跳过（obsolete），
  #156 由 #95 的手工合并提前覆盖，#180 事后补应用；
- 唯一实质冲突：`dma_ctrl_flags` 的 bit 10/11 被 QCOM
  （`DMA_PREP_LOCK/UNLOCK`）和 Dovetail（`DMA_OOB_INTERRUPT/PULSE`）同时占用，
  已把 OOB 标志顺延到 **bit 12/13**；
- 编译：`6.18.30-gf23fe664cd6a-dirty`，0 错误，Image 49 MB，
  359 个 Cobalt 符号；
- 记录：[qcom-6.18.30-conflict-probe.md](qcom-6.18.30-conflict-probe.md)

### 阶段 5：QCOM 镜像 QEMU 启动

**目标**：验证"QCOM 6.18.30 + Dovetail + Xenomai"不仅编译通过，还能在运行时
正常初始化中断管线、Cobalt、timer 和 SMP。

**做法**：复用 L2 的最小 initramfs，只把内核换成 `qcom-6.18/arch/arm64/boot/Image`：

```bash
/tmp/qemu-arm-1.16/usr/bin/qemu-system-aarch64 \
  -M virt -cpu cortex-a57 -smp 2 -m 1G \
  -kernel qcom-6.18/arch/arm64/boot/Image \
  -initrd /tmp/initramfs-arm64.cpio.gz \
  -append "console=ttyAMA0" -nographic -no-reboot
```

**结果**（2026-12-06）：

```
[ OK ] uname                  6.18.30-gf23fe664cd6a-dirty
[ OK ] xenomai version        3.3.3
[ OK ] online cpus            0-1
[ OK ] arch_timer IRQs        total = 778
[ OK ] proxy tick             2 CPU(s) registered
[ OK ] pipeline enabled       announced
[ OK ] pipeline stage         announced
[ OK ] Cobalt banner          present
[ OK ] timer wakeups          5 x 1s sleep took 5.01s

L2 PASS
```

- QEMU 使用 GICv2m；
- 无 `BUG`/`WARNING`/`Oops`；
- 1.8 的 GIC deferred replay 问题（patch 0176）**在 QEMU 上没有复发**；
- 局限：QEMU 的 GIC 是模拟的，板子（GICv3 + 真实时序 + pinctrl/spmi 驱动）
  仍需实测，不能仅凭此判定板级无问题。

## 已验证 / 未验证

已验证：

- 上游 6.18 + Xenomai 在 x86/arm64 能启动，timer/latency 正常；
- QCOM 6.18.30 + 212 patch + Xenomai 能编译；
- **QCOM 镜像在 QEMU arm64 启动通过（L2 PASS）**，1.8 的 GIC deferred
  replay 问题在 QEMU 上未复发；
- **完整性对比通过**：集成树覆盖 Dovetail 权威 delta，**文件集完全一致**
  （457 文件），行级唯一差异是故意的 DMA 位号调整；Dovetail 特征删除行残留为 0；
- **真实 BSP 配置重编通过**：按 recipe 顺序合并 defconfig/prune/qcom/bsp-additions
  + dovetail/xenomai，0 错误，1132 个模块，QEMU 启动 L2 PASS；
- **Yocto wrynose 层已移植**：211 patch 干跑全部可应用，Xenomai 归档
  sha256 与适配补丁校验通过；
- **实际 bitbake 构建通过**：`meta-qcom-xenomai` 分支 `qli2.0`（tag
  `v0.2-qli2.0`）构建 `qcom-minimal-image`，**9556/9556 任务成功**，
  rootfs 944 MB，内核 6.18.30 DOVETAIL；
- **Yocto 镜像 QEMU 启动通过**：`init=/bin/sh` 下 `/proc/xenomai/version`
  = 3.3.3，`/dev/rtdm` 节点存在，`latency` 0 overrun；详见
  [image-qemu-validation.md](image-qemu-validation.md)。

未验证：

- 板级启动（RB3 近似验证 / 客户生产硬件，等 William 确认型号）；
- QEMU 的 systemd 完整登录（QEMU `virt` 缺 `/dev/ttyMSM0`，预期受阻，
  不影响内核/Cobalt 结论）。

## 仓库脏状态说明

| 仓库 | 未提交内容 | 处理 |
|------|-----------|------|
| `qcom-6.18` | prepare-kernel 改的 Makefile/Kconfig + 符号链接 | 不属于补丁序列，可忽略 |
| `linux-dovetail-*` | 同上 + 编译产物 | 可忽略 |
| `xenomai` | `__trace_puts` 修复（1 个文件） | **重要，勿 `git clean`** |
| 项目笔记仓库 | `notes/qli2.0/*`、邮件/文档 | 按需提交 |

## 相关文档

- [step0-x86-qemu-runbook.md](step0-x86-qemu-runbook.md) — x86 QEMU 可复现命令流水
- [dovetail-6.18-qemu.md](dovetail-6.18-qemu.md) — x86 验证结果
- [dovetail-6.18-arm64.md](dovetail-6.18-arm64.md) — arm64 L1/L2 结果
- [qcom-6.18.30-conflict-probe.md](qcom-6.18.30-conflict-probe.md) — 冲突探针记录
- [bsp-config-rebuild.md](bsp-config-rebuild.md) — 真实 BSP 配置来源、合并顺序与 QEMU 验证
- [yocto-wrynose-layer.md](yocto-wrynose-layer.md) — Yocto wrynose 层移植说明与校验
- [image-qemu-validation.md](image-qemu-validation.md) — qli2.0 镜像的 QEMU 启动与 Xenomai 验证
- `notes/step0/NOTES-step0-validate.md` — 1.8 项目的等价记录
