# QLI 2.0（QCOM 6.18.30）Dovetail 冲突探针

目的：在正式移植前量化"上游 Dovetail 6.18 系列"落到 **QCOM 6.18.30** 上的冲突量，
为工作包和报价提供依据。执行日期：2026-12-06。

## 基线

| 项 | 值 |
|----|----|
| QCOM 树 | `qcom-6.18/`，`qualcomm-linux/kernel` tag `qcom-6.18.y-20260615.1` |
| SRCREV | `5086fd78561b5f1a8824806decd2e9bf2cfe3d6f`（Linux **6.18.30**） |
| Dovetail | `v6.18.y-dovetail`，212 个 patch（基于 Linux 6.18.2；分支 tip 已合到 6.18.65） |
| 方法 | 逐个 `git am --3way`，冲突处人工合并；为此把 Dovetail 分支对象 fetch 进 QCOM 仓以启用真正的 3-way |
| 结果分支 | `qcom-6.18/dovetail-integration` |

> 备注：上游另有 `v6.18.29-dovetail4` tag，比 6.18.30 只差一个 stable 版本，
> 可作为将来"减少漂移"的替代基线选项。

## 结果

- 212 个 patch 中：**210 个形成提交**（另有 1 个清理提交，见"完整性对比"）；
- **#179 跳过**（目标函数已被 6.18.30 删除，补丁为空，obsolete）；
- **#156 已由 #95 的手工合并提前完成**（无独立提交，改动已在树中）；
- **#180 补应用**（循环在 #179 残留 rebase 目录时失败，后续补上）；
- **冲突 patch：11 个**（#22、#51、#78、#85、#86、#88、#95、#178、#181、#185、#194）。

冲突率约 5%，且全部可解，没有需要重写 Dovetail 逻辑的冲突。

## 冲突清单与解决方式

| # | Patch | 文件 | 冲突性质 | 解决 |
|---|-------|------|----------|------|
| 22 | genirq: irq_pipeline: add IRQ pipeline core | `kernel/irq/cpuhotplug.c`, `kernel/sched/idle.c` | stable 重构 | QCOM 新 API + Dovetail 语义：`hybrid_spinlock`、`idle_call_stop_or_retain_tick()` + `irq_pipeline_can_idle()` |
| 51 | drivers: irqchip: advertise immediate readiness | `drivers/soc/qcom/smp2p.c` | 并行新增字段 | 两者都保留：`irq_get_irqchip_state` + `.flags = IRQCHIP_PIPELINE_SAFE` |
| 78 | x86: irq_pipeline: add IRQ pipeline core | `arch/x86/mm/fault.c` | 上游把 `local_irq_disable()` 移到外层 | 跟上游结构，外层改为 `local_irq_disable_full()` |
| 85 | x86: dovetail: route traps | `arch/x86/mm/fault.c` | 函数签名/返回路径重构 | 适配 `do_user_addr_fault(..., state)`；`cond_disable_irqs()` 放外层 |
| 86 | x86/fpu: dovetail: enable alt scheduling | `arch/x86/kernel/fpu/core.c` | 上游 KVM XFD 修复 | 保留上游 body，改用 `flags = fpregs_lock(); fpregs_unlock(flags)` |
| 88 | dmaengine: dovetail: OOB requests | `include/linux/dmaengine.h` | **位号排他冲突** | QCOM 保留 10/11；Dovetail `DMA_OOB_INTERRUPT/PULSE` 改为 **12/13** |
| 95 | net: dovetail: OOB networking | `include/linux/netdevice.h` | 注释更新 + 新调用 | 保留 `netif_tx_owned()` 注释 + `netif_tx_unlock_oob()` |
| 178 | arm: Rename/move fault_entry | `arch/arm/mm/fault.c` | 上游删除了 `do_kernel_address_page_fault` | 接受删除；其余改 `dovetail_fault_entry/exit`；恢复 `running_inband()` 块 |
| 181 | arm: alignment trap ordering | `arch/arm/mm/alignment.c` | 上游删除 hardening | 采纳"先 mark_trap_entry 再开中断"；不加回 hardening |
| 185 | arm: IRQ state in trap entry | `arch/arm/mm/fault.c` | 目标函数已删除 | 接受删除；补丁的其它文件改动正常提交 |
| 194 | ARM: fix trap routing | `arch/arm/mm/alignment.c` | 上游 include 变化 | 保留 `linux/unaligned.h`，加 `asm/trap_entry.h`，切换 `dovetail_fault_*` |

另：#179 目标为已删除函数 → 跳过（obsolete）；#156 为纯注释整理，已在 #95 中完成。

## 关键发现

1. **唯一的实质冲突：DMA 控制位**
   QCOM 在 6.18.30 占用了 `dma_ctrl_flags` 的 bit 10/11（`DMA_PREP_LOCK/UNLOCK`），
   Dovetail 也把 bit 10/11 给了 `DMA_OOB_INTERRUPT/PULSE`。
   已把 OOB 标志顺延到 **bit 12/13**；这条必须在交付补丁集中固化并注释。

2. **大部分冲突来自 6.18.3–6.18.30 的 stable 重构**
   `kernel/sched/idle.c`、`arch/x86/mm/fault.c`、`arch/arm/mm/*` 都在 6.18.2 之后被
   上游改过。解决模式统一为"跟上游新结构，套 Dovetail 语义"，没有逻辑冲突。

3. **方法论问题：`format-patch --first-parent` 可能不完整**
   ARM `running_inband()` 代码块不在 212 个 patch 中（经合并带入分支）。
   #178 的冲突解决把它补回了集成树。
   **后续必须用"集成树 vs Dovetail 分支 tip"的逐文件对比验证完整性**，不能只看 patch 数量。

4. **QLI 2.0 的 Yocto base 是 wrynose**，内核 recipe 为 `linux-qcom_6.18.bb`，
   与 1.8 的 `linux-qcom-custom_6.6.bb` 不同，Yocto 层需要相应改造。

## 编译验证 ✅（2026-12-06）

```bash
bash xenomai/scripts/prepare-kernel.sh --linux=$PWD/qcom-6.18 --arch=arm64 --verbose
cd qcom-6.18
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
./scripts/config --enable CONFIG_IRQ_PIPELINE
./scripts/config --enable CONFIG_DOVETAIL
./scripts/config --enable CONFIG_XENOMAI
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j12 Image
```

| 检查项 | 结果 |
|--------|------|
| 编译错误 | **0** |
| 内核版本 | `6.18.30-gf23fe664cd6a-dirty` |
| 产物 | `arch/arm64/boot/Image`，49 MB，ARM64 boot executable |
| Cobalt/Xenomai 符号 | 359 个 |
| 关键符号 | `arch_irq_pipeline_init`、`CoBaLt_ftrace_puts` 存在 |

结论：11 处手工合并没有引入编译错误，QLI 2.0 内核（QCOM 6.18.30 + Dovetail +
Xenomai 3.3.3）可以编译通过。

## QEMU 启动验证 ✅（2026-12-06）

用探针产物 + L2 的最小 initramfs 在 QEMU virt 上启动：

```bash
/tmp/qemu-arm-1.16/usr/bin/qemu-system-aarch64 \
  -M virt -cpu cortex-a57 -smp 2 -m 1G \
  -kernel qcom-6.18/arch/arm64/boot/Image \
  -initrd /tmp/initramfs-arm64.cpio.gz \
  -append "console=ttyAMA0" -nographic -no-reboot
```

输出：

```
=== L2: Dovetail 6.18 + Xenomai 3.3.3 on arm64 QEMU ===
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

| 检查项 | 结果 |
|--------|------|
| 启动 | 正常，检查完成后 poweroff |
| SMP | 2 核 |
| arch_timer PPI | 778 次中断（1.8 的 bug 特征是 0） |
| proxy tick | CPU0/CPU1 各 1 个 |
| timer | 5 × 1s = 5.01s |
| dmesg | 无 `BUG`/`WARNING`/`Oops` |
| GIC | QEMU GICv2m |

**意义**：1.8 项目的 GIC deferred replay 问题（patch 0176）在 6.18.30 + 当前
Dovetail 系列下**在 QEMU 上没有复发**。

**局限**：QEMU 的 GIC 是模拟的（GICv2m），板子使用 GICv3 + 真实时序，且
pinctrl-msm、spmi-pmic-arb、rpmh 等板级驱动只有在硬件上才会运行。因此这一步
**不能替代上板验证**。

## 完整性对比 ✅（2026-12-06）

**为什么做**：`git format-patch --first-parent` 生成的 212 个 patch 可能漏掉
通过分支合并带入的改动（ARM `running_inband()` 块就是例子）。

**权威口径**：主线 **6.18.65**（`4700e3ad`）→ Dovetail tip 的净差异。
以 6.18.65 为基点可以把 6.18.3–65 的 stable 改动全部消掉，只剩 Dovetail 改动。

### 控制实验：patch 序列是否自洽

在 6.18.2（`78d82960`）上按序应用 212 个 patch：

- **在 #156 失败**：`include/linux/netdevice.h` 的改前状态与 patch 156 的预期不符；
- 原因：patch 156 的预期状态（`netif_tx_unlock` 的注释顺序）在
  "6.18.2 + 前 155 个 patch"上不存在，它来自**分支合并后的状态**；
- 结论：**first-parent patch 序列不是分支改动的完整、自洽表示**，
  必须用权威 delta 校验。

> 这也解释了为什么我们在 #95 手工合并后，#156 自然变成 no-op。

### 集成树覆盖检查

| 检查 | 结果 |
|------|------|
| 权威 delta | **457 文件，+18993 / −1876**（41 新增，416 修改） |
| 我们的集成（vs QCOM 基线） | **457 文件，+18989 / −1874** |
| 文件集差异 | **无**（`mm/huge_memory.c` 的陈旧注释已由清理提交 `7a68c4e0` 移除） |
| 新增行覆盖 | 457 个文件全部检查；唯一缺失是 `include/linux/dmaengine.h` 的 2 行——**故意的位号顺延到 12/13** |
| Dovetail 特征删除行残留 | **0**（`dovetail`/`irq_pipeline`/`oob`/`hybrid_spinlock` 等） |
| 清理提交 | `7a68c4e0` `mm: huge_memory: drop stale irq_pipeline comment`（纯注释，未重编） |

### 结论

- 集成树**完整覆盖**权威 Dovetail delta，**文件集完全一致**；除故意修改的
  DMA 位号外没有遗漏；
- 交付时补丁应从我们的集成分支生成（对 QCOM 6.18.30 自洽），
  并在文档中注明"权威 delta"用于核对；
- 控制树（`/tmp/dovetail-control`，6.18.2 + 155 个 patch，停在 #156）已删除；
  Dovetail 的对象仍保留在 `qcom-6.18/.git` 的 `refs/dovetail/v6.18.y-dovetail` 中。

## 结论

- 冲突率约 5%，全部可解；唯一需要固化的是 **DMA 标志位号**；
- 补丁序列 + 手工合并后**编译通过**；
- QCOM 镜像在 QEMU arm64 启动通过（L2 PASS），未发现运行时致命问题；
- 与 Dovetail 权威 delta 的完整性对比通过。

