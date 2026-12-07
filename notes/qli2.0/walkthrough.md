# QLI 2.0 迁移全流程 — 阅读版

> 这份文档按"为什么 → 怎么做 → 得到什么 → 学到什么"讲完整条线，
> 适合通读和温习。每一步的详细命令在各自的笔记里（文末索引）。
>
> 时间：2026-12-06　项目：Xenomai/Dovetail on QCOM QLI 2.0

## 0. 这件事的背景

客户之前用的是 **QLI 1.8（QCOM Linux 6.6.119）**，我们交付了
`meta-qcom-xenomai` v0.3：Dovetail + Xenomai Cobalt，RB3 Gen2 上 latency ~20µs。

现在客户要迁移到 **QLI 2.0**：

- 内核从 6.6.119 → **6.18.30**
- Yocto 从 scarthgap → **wrynose**
- 硬件从 RB3 换成**生产硬件**（不再是 RB3）
- 交付物不变：Yocto 层 + Dovetail 补丁 + Xenomai + 配置 + 板级验证

商务上 William 还在内部确认 scope，所以我们的策略是：
**先把技术上的"可行性和工作量"用最低成本摸清**，不依赖他的回复。

## 1. 先理解三个东西

```
① Dovetail        ② Xenomai              ③ QCOM 内核
   (内核补丁)         (实时核 Cobalt)          (厂商 BSP)
   linux-dovetail    xenomai/                qcom-6.18
        └──────────────┴───────────────────────────┘
              prepare-kernel.sh 把 ② 链接进 ①/③
```

- **Dovetail**：给 Linux 加"中断管道 + oob 执行域"，让实时任务能绕过
  in-band 调度。它是一组改内核的补丁。
- **Xenomai/Cobalt**：跑在管道上的实时内核（调度类、定时器、syscall 表、
  RTDM 驱动）。源码在 Xenomai 仓库，构建时由 `prepare-kernel.sh` 接进内核树。
- **QCOM 内核**：客户实际用的 BSP（6.18.30），我们必须以它为基线，而不能
  用上游 mainline 替换。

**核心难点**：Dovetail 的上游补丁基于 mainline 6.18.x（且序列基于 6.18.2），
QCOM 的 6.18.30 有几千个厂商补丁。要把前者"合"到后者上，并让它编译、启动。

## 2. 总体策略：两条验证线 + 一个交付物

```
上游验证线（证明"路本身通"）
  x86 QEMU → arm64 编译 → arm64 QEMU
        │
        ▼
目标集成线（证明"能拼起来"）
  QCOM 6.18.30 + Dovetail 补丁 → 冲突探针 → 编译 → QEMU
        │
        ▼
交付线（证明"能上板/能交付"）
  真实 BSP 配置 → Yocto wrynose 层 → （待）bitbake → 板级
```

为什么先做上游？
因为如果上游 6.18 + Xenomai 3.3.3 本身就有大量 API 漂移，工作量会完全
不同。先用最便宜的方式（x86 QEMU）暴露，再逐级加成本。

## 3. 阶段 1：x86_64 QEMU 验证（上游）

**问题**：Dovetail 6.18 和 Xenomai 3.3.3 能不能编译、启动、跑 latency？

**做法**：

```bash
git clone -b v6.18.y-dovetail linux-dovetail    # 6.18.65
git clone -b stable/v3.3.x xenomai              # 3.3.3
prepare-kernel.sh --arch=x86
make x86_64_defconfig + IRQ_PIPELINE/DOVETAIL/XENOMAI
make -j12
qemu-system-x86_64 -kernel bzImage ...
```

**结果**：

- 第一次编译就停：`__trace_puts()` 在 6.18 去掉了长度参数；
- 修复 `xenomai/kernel/cobalt/posix/syscall.c` 后通过；
- 启动成功：`IRQ pipeline enabled`、`Cobalt v3.3.3`；
- `latency`：空闲 3350 ns，10 秒测试最大 206 µs（QEMU，不代表板子）。

**学到**：6.18 与 Xenomai 3.3.3 的差异很小，只有一处 API 漂移。这是后续
所有工作的"信心基线"。

详细：[step0-x86-qemu-runbook.md](step0-x86-qemu-runbook.md)、
[dovetail-6.18-qemu.md](dovetail-6.18-qemu.md)

## 4. 阶段 2：arm64 交叉编译（L1）

**问题**：arm64 的 Dovetail 代码（entry/fpsimd/smp/irq_pipeline）能不能编过？
x86 通过不代表 arm64 通过，而目标板是 aarch64。

**做法**：用 git worktree 开一棵干净树（避免污染 x86 构建），
`ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-`，`-j12 Image`。

**结果**：0 错误，Image 48 MB，359 个 Cobalt 符号，没有新增适配补丁。

## 5. 阶段 3：arm64 QEMU 启动（L2）

**问题**：编过 ≠ 能跑。需要验证 SMP、timer、proxy tick、Cobalt 初始化。

**做法**：

- 自写一个静态 aarch64 init（挂 proc、读 `/proc/xenomai`、检查中断计数、
  跑 `clock_nanosleep` 循环、poweroff），打包成最小 initramfs；
- `-M virt -cpu cortex-a57 -smp 2`（1.8 只测过单核）。

**结果**：L2 PASS —— 2 核 online、arch_timer 823 次、proxy tick 2 CPU、
timer 5.01s。

**插曲 1**：宿主 QEMU 包半升级（binary 1.5 / 模块 1.16）导致启动 abort，
改用官方 .deb 解压出的 1.16，无需 sudo。
**插曲 2**：测试脚本自身有 bug（无符号 `-1 > 0` 恒真，把 "not found"
误判成 OK），修正后重跑。

**学到**：验证脚本本身也要被验证；每层都要有"正反判据"。

详细：[dovetail-6.18-arm64.md](dovetail-6.18-arm64.md)

## 6. 阶段 4：QCOM 6.18.30 冲突探针（核心）

**问题**：212 个 Dovetail patch 打到 QCOM 6.18.30 上，到底有多少冲突？

**做法**：

1. 按 tag `qcom-6.18.y-20260615.1` 取 QCOM（= SRCREV `5086fd78`，6.18.30）；
2. 从 `v6.18.y-dovetail` 生成 212 个 patch（基于 6.18.2）；
3. 把 Dovetail 对象 fetch 进 QCOM 仓，让 `git am --3way` 有 base blob；
4. 逐个 `git am --3way`，冲突手工合并；
5. 编译。

**结果**：

- 212 个 patch → **210 个补丁提交**（+1 个清理提交 = 211）；
- **11 处冲突**（约 5%）；
- 唯一实质冲突：`dma_ctrl_flags` 的 bit 10/11 被 QCOM 和 Dovetail 同时占用，
  Dovetail 的 `DMA_OOB_*` 顺延到 **12/13**；
- 其余是 6.18.3–30 的 stable 重构（idle/fault/alignment/fpu）和上游删除代码；
- 编译 0 错误，Image 49 MB。

**方法论发现（很重要）**：

- `format-patch --first-parent` **不能完整表示分支改动**（ARM `running_inband`
  块来自 merge）；
- 所以后来做了"权威 delta"对比：`6.18.65 → Dovetail tip`，确认集成树
  457 个文件全部覆盖，唯一差异是故意的 DMA 位号。

详细：[qcom-6.18.30-conflict-probe.md](qcom-6.18.30-conflict-probe.md)

## 7. 阶段 5：QCOM 镜像 QEMU 启动

**问题**：冲突解完、编过，运行时会不会出事？尤其是 1.8 的 GIC
deferred-replay 问题（patch 0176）会不会复发？

**做法**：用同一个 L2 initramfs，只换 QCOM 内核。

**结果**：L2 PASS —— arch_timer 778 次、proxy tick 2、timer 5.01s、
无 BUG/WARNING。**1.8 的 GIC 问题在 QEMU 上没有复发**。

**局限**：QEMU 是 GICv2m 模拟；板子是 GICv3 + 真实板级驱动，仍需上板。

## 8. 阶段 6：真实 BSP 配置重编

**问题**：探针用的是纯 defconfig，不是客户 BSP 的真实配置。

**真实配置来源**（QLI 2.0 recipe）：

```
defconfig + prune.config + qcom.config + bsp-additions.cfg
```

`bsp-additions.cfg` 取自 `meta-qcom@ef0004df`；配置由
`cml1.bbclass` 的 `find_cfgs()` 自动合并。

**结果**：

- 与探针 defconfig 有 **2252 项差异**；
- `PROVE_LOCKING`/`LOCKDEP` 未启用；
- Image 33 MB、**1132 个模块**；
- QEMU：L2 PASS，arch_timer 2460、timer 5.02s。

**已知偏差**：`CONFIG_MIGRATION=y` 被内核 `select` 强制，`xenomai.cfg` 的
`=n` 无法生效（1.8 也有），不影响启动。

详细：[bsp-config-rebuild.md](bsp-config-rebuild.md)

## 9. 阶段 7：Yocto wrynose 层移植

**问题**：把内核集成结果变成客户可用的 Yocto 层。

**做法**（详见专门笔记）：

1. 读 2.0 的 `linux-qcom_6.18.bb`、`cml1.bbclass`、`qcom-base.inc`、
   `qcom-common.inc`、machine conf、kas 配置；
2. 在 `meta-qcom-xenomai` 建 `qli2.0` 分支；
3. `format-patch` 生成 211 个 patch → `dovetail-patches.inc`；
4. 写 `linux-qcom-dovetail_6.18.bb`（require 基础 recipe + patch + cfg +
   Xenomai 源码 + `prepare-kernel` task）；
5. 更新 `layer.conf`（provider、DTB、RT cmdline、wrynose 兼容）；
6. 新增 `ci/linux-qcom-dovetail-6.18.yml`（kas 选内核）；
7. 删除旧的 6.6 recipe（否则 BitBake 解析失败）。

**校验**：211 个 patch 干跑全部应用（212 commits，0 失败）；Xenomai 归档
sha256 一致；6.18 适配补丁 dry-run 通过。

**P0 实际验证（2026-12-07）**：在 Laptop 上建了最小 wrynose 工作区，
`bitbake -p`（3810 recipe，0 错误）和 `bitbake -c configure linux-qcom-dovetail`
（729 tasks，0 失败）都通过；211 个 patch 全部应用，`.config` 三个开关正确、
LOCKDEP 关闭。

**剩余阻塞**：完整镜像构建仍需约 80–120 GB 磁盘，当前机器剩 ~29 GB；板级验证
等硬件。

详细：[yocto-wrynose-layer.md](yocto-wrynose-layer.md)

## 10. 几个贯穿始终的方法论

### 10.1 先上游、后厂商

先用上游树证明 Dovetail+Xenomai 在 6.18 上可行，再处理 QCOM 的 BSP。
否则一个编译错误你分不清是"上游不兼容"还是"厂商补丁冲突"。

### 10.2 3-way 合并需要 base blob

浅克隆的 QCOM 树没有 6.18.2 的对象，`git am --3way` 会报
`could not build fake ancestor`。必须把 Dovetail 分支对象 fetch 进 QCOM 仓。

### 10.3 patch 序列 ≠ 分支改动

`format-patch --first-parent` 会漏掉 merge 带入的改动。完整性对比要用
**权威 delta**：`git diff <mainline tag> <dovetail tip>`。

### 10.4 每一层都有正反判据

| 层 | 正判据 | 反判据 |
|----|--------|--------|
| 编译 | `Image is ready` | `error:` |
| 启动 | `L2 PASS` / SSH 就绪 | `Kernel panic` / 无输出 |
| 运行时 | Cobalt banner、proc 文件、timer 计数 | arch_timer=0、卡死、BUG |
| 补丁 | 干跑 0 失败 | `git am` 停住 |
| 完整性 | 文件集/新增行覆盖 | 缺失文件/行 |

### 10.5 测试脚本本身也要验证

L2 的 init 曾把 "not found" 误判为 OK（无符号比较 bug）。如果没发现，
就会带着一个假的 PASS 继续往下走。

## 11. 当前状态

| 项 | 状态 |
|----|------|
| 上游 6.18 + Xenomai x86/arm64 QEMU | ✅ |
| QCOM 6.18.30 冲突探针（11 冲突） | ✅ |
| 集成树完整性对比 | ✅ |
| QCOM 镜像 QEMU 启动 | ✅ |
| 真实 BSP 配置重编 + QEMU | ✅ |
| Yocto wrynose 层代码 + 干跑校验 | ✅ |
| **bitbake -p / configure / 内核构建** | ✅ 1376 tasks，0 失败 |
| **Yocto 镜像 QEMU 启动** | ✅ L2 PASS（arch_timer 2329） |
| **完整镜像构建** | ⏳ 磁盘不足（~29 GB vs ~80–120 GB） |
| **板级验证** | ⏳ 等客户生产硬件 |

## 12. 关键路径与版本索引

| 名称 | 位置 / 值 |
|------|-----------|
| 集成内核树 | `qcom-6.18/`，分支 `dovetail-integration` |
| 基线 | `5086fd78561b...`（tag `qcom-6.18.y-20260615.1`，6.18.30） |
| 集成结果 | `7a68c4e08575...`（211 commits） |
| Dovetail 权威 tip | `25788a6f4`（`refs/dovetail/v6.18.y-dovetail`） |
| 权威 delta 基点 | `4700e3ad`（Linux 6.18.65） |
| Yocto 层 | `meta-qcom-xenomai`，分支 `qli2.0`，tag `v0.1-qli2.0`（提交 `1e1b8f8`） |
| QLI 2.0 层 revision | meta-qcom `ef0004df...`，meta-qcom-distro `775dc8c...` |

## 13. 术语表

| 术语 | 含义 |
|------|------|
| Dovetail | 给 Linux 加中断管道 + oob 执行域的内核补丁 |
| Cobalt | Xenomai 3 的实时内核核心（双内核方案） |
| oob / in-band | 带外实时域 / 常规 Linux 域 |
| IRQ pipeline | 两阶段中断管道（oob stage → in-band stage） |
| proxy tick | 把 tick 设备代理给 oob 域的机制 |
| prepare-kernel.sh | 把 Xenomai 源码"接线"进内核树的脚本 |
| 权威 delta | `6.18.65 → Dovetail tip` 的净差异，用于完整性核对 |
| L1 / L2 | 本文的 arm64 编译 / arm64 QEMU 启动阶段 |

## 14. 详细笔记索引

- [step0-x86-qemu-runbook.md](step0-x86-qemu-runbook.md) — x86 QEMU 可复现命令流水
- [dovetail-6.18-qemu.md](dovetail-6.18-qemu.md) — x86 验证结果
- [dovetail-6.18-arm64.md](dovetail-6.18-arm64.md) — arm64 L1/L2
- [qcom-6.18.30-conflict-probe.md](qcom-6.18.30-conflict-probe.md) — 冲突探针 +
  完整性对比 + QEMU
- [bsp-config-rebuild.md](bsp-config-rebuild.md) — 真实 BSP 配置重编
- [yocto-wrynose-layer.md](yocto-wrynose-layer.md) — Yocto 层移植记录
- [README.md](README.md) — 简明总览与状态
