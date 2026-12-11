# QLI 2.0（Linux 6.18.30）GIC deferred-replay 风险分析

> 日期：2026-12-11
>
> 背景：QLI 1.8（6.6.119）曾因 QCOM GIC 的 `handle_enforce_irqctx`
> 与 Dovetail deferred in-band replay 交互问题导致启动挂死，靠 patch 0176
> 修复（`irqdesc.c` + `chip.c` 三处）。QLI 2.0 迁移到 6.18 后没有移植该补丁，
> QEMU 也未复现，需要在硬件到货前判断该风险是否仍然存在。
>
> 结论：**1.8 的挂死路径在 6.18 的 Dovetail 基线中已经被上游重写，
> 不需要移植 0176。** 详见下文。

## 1. 结论摘要

| 1.8 patch 0176 的修复 | 6.18 状态 | 是否需要移植 |
|----------------------|-----------|:---:|
| ① `is_hardirq()` 增加 `in_hardirq()` 判断，避免 deferred replay 被 `handle_irq_desc()` 判为 `-EPERM` | 上游 patch 0022 已把 `IRQS_DEFERRED` 直接视为 hardirq；patch 0160 又补上 `IRQS_FORWARDED` | **否**（语义已覆盖） |
| ② `get_flow_step()` 用 `hard_irqs_disabled()` 区分 PILEUP / REPLAY | 6.18 已删除 PILEUP 状态，重写为 START / REPLAY / FORWARD，并增加 edge IRQ 的兜底判断 | **否**（实现已重构） |
| ③ `handle_percpu_devid_irq()` 用 `should_feed_pipeline()` 清 `IRQS_DEFERRED` | 6.18 仍使用 `may_start_flow()`，replay 后 deferral 位残留 | **建议不移植**（见 §5） |

另外，1.8 的 "WARNING + 静默丢中断" 依赖
`irq_pipeline_debug()` 打开；6.6 中它受 `CONFIG_LOCKDEP` 牵连，
6.18 已改为独立的 `CONFIG_DEBUG_IRQ_PIPELINE`。QLI 2.0 的
`.config` 中该选项为 **n**，因此即使有异常路径也不会走到丢中断分支。

**额外发现（独立问题）**：调试构建下，PCIe MSI/ITS 的 `its_mask_irq()`
会在 oob 上下文使用 in-band 锁，触发 `check_inband_stage()` 报告。
该问题与 deferred replay 无关，上游 6.18 Dovetail 同样存在，详见 §6.2。
交付配置已显式固定 `CONFIG_DEBUG_IRQ_PIPELINE=n`（见 `xenomai.cfg`）。

## 2. 1.8 根因回顾（两个独立原因）

1. **`CONFIG_PROVE_LOCKING=y`**（选中 `CONFIG_LOCKDEP`）在 6.6 中使
   `irq_pipeline_debug()` 为真，`irq_post_check()` 在 hard IRQ 开启时
   `WARN_ONCE` 并 **return true**，`irq_post_stage()` 随即丢弃该 IRQ。
2. **`is_hardirq()` 语义**：6.6 的实现是

   ```c
   if (in_pipeline() || !(desc->istate & IRQS_DEFERRED))
           return true;
   return false;
   ```

   in-band replay 时 `in_pipeline()` 为 false、`IRQS_DEFERRED` 仍置位，
   于是 `is_hardirq()` 返回 false；QCOM GIC 对所有 IRQ 设置了
   `irqd_set_handle_enforce_irqctx()`，`handle_irq_desc()` 因
   `!is_hardirq()` 返回 `-EPERM`，deferred percpu IRQ（含 arch_timer PPI）
   被丢弃。

## 3. 6.18 代码对照

源码：`~/qli2.0/build/tmp/work-shared/rb3gen2-core-kit/kernel-source`
（QLI 2.0 SRCREV `5086fd78561b`，211 个 Dovetail 补丁已应用）

### 3.1 `is_hardirq()` 已覆盖 deferred / forwarded

`kernel/irq/irqdesc.c`：

```c
static inline bool is_hardirq(struct irq_desc *desc)
{
        if (!irqs_pipelined())
                return in_hardirq();

        if (in_pipeline() || (desc->istate & (IRQS_DEFERRED|IRQS_FORWARDED)))
                return true;

        return false;
}
```

- 补丁系列 `patches/0022-genirq-irq_pipeline-add-IRQ-pipeline-core.patch`
  引入 `in_pipeline() || desc->istate & IRQS_DEFERRED`；
- `patches/0160-genirq-irq_pipeline-don-t-enforce-irqctx-on-forwarde.patch`
  增加 `IRQS_FORWARDED`（上游 commit `6b9737dec470`）。

in-band replay 时 `IRQS_DEFERRED` 是置位的（由 `handle_oob_irq()` 在
post 之前设置），所以 `handle_irq_desc()` 的检查：

```c
if (WARN_ON_ONCE(!is_hardirq(desc) && irqd_is_handle_enforce_irqctx(data)))
        return -EPERM;
```

不会触发，**1.8 的 `-EPERM` 丢中断路径已不存在**。

QCOM GIC 仍然对所有 IRQ 设置该 flag，这一点没有变化：

- `drivers/irqchip/irq-gic-v3.c:1636`
- `drivers/irqchip/irq-gic.c:1079`

因此关键是 Dovetail 侧语义，而不是 GIC 侧行为。

### 3.2 `get_flow_step()` 已重构，无 PILEUP 状态

`kernel/irq/chip.c`：

```c
static inline int get_flow_step(struct irq_desc *desc)
{
        if (likely(!irqs_pipelined() || in_pipeline()))
                return IRQ_FLOW_START;

        WARN_ON(irq_pipeline_debug() && running_oob());

        if (desc->istate & IRQS_FORWARDED)
                return IRQ_FLOW_FORWARD;

        if (desc->istate & IRQS_DEFERRED)
                return IRQ_FLOW_REPLAY;

        return irq_settings_is_oob(desc) ? IRQ_FLOW_FORWARD : IRQ_FLOW_REPLAY;
}
```

- 硬件入口（`in_pipeline()`）→ START；
- in-band replay → REPLAY；
- 即使 `IRQS_DEFERRED` 被提前清掉，非 oob IRQ 仍兜底为 REPLAY；
- 6.6 的 PILEUP 分类与 `hard_irqs_disabled()` 判断已不存在，
  对应 1.8 修复 ② 无移植对象。

`should_feed_pipeline()`（同文件）在 REPLAY/FORWARD 时清位并返回
false，只有 START 才返回 true 进入 `handle_oob_irq()`。也就是说
**replay 路径不会再调用 `handle_oob_irq()`**，自然也不会出现
"hard irqs on posting IRQ to Linux" 的告警/丢弃。

### 3.3 debug 开关已与 LOCKDEP 解耦

`include/asm-generic/irq_pipeline.h`：

```c
static __always_inline bool irq_pipeline_debug(void)
{
        return IS_ENABLED(CONFIG_DEBUG_IRQ_PIPELINE) &&
                !irq_pipeline_oopsing;
}
```

QLI 2.0 当前内核配置：

```
CONFIG_DEBUG_KERNEL=y
# CONFIG_DEBUG_IRQ_PIPELINE is not set
# CONFIG_DEBUG_DOVETAIL is not set
# CONFIG_PROVE_LOCKING is not set
```

即 `irq_post_check()` 不会执行 `hard_irqs_disabled()` 检查，
`irq_post_stage()` 不会丢弃 IRQ。1.8 的 LOCKDEP 触发路径在 6.18
不复存在。

## 4. 上游现状核对

2026-12-11 拉取 `v6.18.y-dovetail` 分支的 `kernel/irq/chip.c` 和
`kernel/irq/irqdesc.c`，与 QLI 2.0 树逐段比对：

- `is_hardirq()` 完全一致（含 `IRQS_DEFERRED|IRQS_FORWARDED`）；
- `handle_percpu_devid_irq()` 完全一致（仍使用 `may_start_flow()`）。

说明 QLI 2.0 的这 211 个补丁与上游 6.18 Dovetail 当前状态一致，
没有遗漏后续修复。

## 5. 残余问题：percpu devid 的 deferral 位残留

`handle_percpu_devid_irq()` 在 REPLAY 时走的是：

```c
flow = get_flow_step(desc);
if (irqs_pipelined()) {
        if (may_start_flow(flow)) {     /* 仅 START 为真 */
                ... handle_oob_irq() ...
                return;
        } else if (flow == IRQ_FLOW_FORWARD) {
                handle_irq_event_percpu(desc);
                return;
        }
}
/* REPLAY: 直接执行 action，未调用 should_feed_pipeline() */
```

因此 replay 完成后 `IRQS_DEFERRED` 仍保持置位（其他 flow handler
通过 `should_feed_pipeline()` 会清掉）。影响评估：

1. **不会再丢中断**：6.18 的 `is_hardirq()` 把 DEFERRED 视为 hardirq，
   反而使 `enforce_irqctx` 检查通过；
2. **语义上变得更宽松**：该 desc 之后即使在进程上下文调用
   `handle_irq_desc()`，也会被当作 hardirq 放行，弱化了 GIC
   `enforce_irqctx` 的保护。但 percpu devid IRQ 的软件触发路径很少
   （`resend_irqs` 走 irq_work 且自身检查 flag），实际风险低；
3. **上游同样如此**，不是 QCOM 分支引入的偏差。

结论：**不把 1.8 的修复 ③ 移植进 6.18**。偏离上游会带来维护成本，
而它在 6.18 语义下不构成启动/丢中断风险。板上若出现与 percpu IRQ
相关的异常，再作为候选 hardening 处理。

## 6. QEMU 实证（CONFIG_DEBUG_IRQ_PIPELINE=y）

为了验证上述结论，做了一次对照构建：

1. 在已构建的 6.18.30 树上把
   `# CONFIG_DEBUG_IRQ_PIPELINE is not set` 改为 `=y`；
2. 强制重编 `linux-qcom-dovetail`；
3. 用原有 `qcom-minimal-image` rootfs 在 QEMU `virt,gic-version=3` 启动
   （GICv3 驱动同样会对所有 IRQ 设置 `enforce_irqctx`，arch timer 走
   同样的 deferred percpu replay 路径）；
4. 检查启动日志中是否出现 `hard irqs on posting`、`-EPERM`、
   `Kernel panic` 或 BUG。

构建：`bitbake -c compile -f linux-qcom-dovetail` 成功，
`include/generated/autoconf.h` 确认 `CONFIG_DEBUG_IRQ_PIPELINE 1`。

### 6.1 结果 A：virtio-mmio（干净对照）

为避免 PCI/MSI 路径干扰，用 `virtio-blk-device`（MMIO）启动：

```
qemu-system-aarch64 -M virt,gic-version=3 -cpu max -smp 4 -m 2048 \
  -kernel .../arch/arm64/boot/Image \
  -drive file=rootfs.img,if=none,id=hd0,format=raw,snapshot=on \
  -device virtio-blk-device,drive=hd0
```

结果：

| 检查项 | 结果 |
|--------|------|
| 启动 / Cobalt | ✅ `Cobalt v3.3.3 [DEBUG]` |
| `latency -P 99 -T 10` | ✅ `overrun 0`（QEMU 数值无硬件参考意义）|
| `switchtest` | ✅ 正常运行 |
| `hard irqs on posting` | ✅ 未出现 |
| `-EPERM` / `irqctx` | ✅ 未出现 |
| `Spurious percpu IRQ` | ✅ 未出现 |
| `WARNING:` / `BUG:` / panic | ✅ 未出现 |

调试检查在整个测试期间保持有效（没有触发
`irq_pipeline_oopsing`），因此这是对 deferred percpu replay 路径的
有效验证。

### 6.2 结果 B：virtio-pci（发现另一个独立问题）

用默认 `-drive if=virtio`（PCI + MSI-X/ITS）启动时，内核在
`virtio_blk` probe 阶段报出：

```
IRQ pipeline: some code running in oob context 'Xenomai'
              called an in-band only routine
  its_send_single_command+0x24
  lpi_update_config+0xa4
  its_mask_irq+0x2c
  irq_chip_mask_parent
  handle_fasteoi_irq
  generic_pipeline_irq_desc
  gic_handle_irq
  ...
```

这是 **PCIe MSI（ITS/LPI）路径** 的问题，与 deferred replay 无关：

- 非 oob 的 MSI 中断在 pipeline 入口（oob stage）由
  `handle_fasteoi_irq()` 执行 `mask_cond_eoi_irq()`；
- GIC ITS 的 `its_mask_irq()` → `its_send_single_command()` 使用
  `raw_spin_lock_irqsave(&its->lock)`，这是 in-band 锁；
- Dovetail 检测到 oob 上下文调用了 in-band-only 例程并报告。

影响评估：

1. **交付配置（`CONFIG_DEBUG_IRQ_PIPELINE=n`）下不会打印**——
   `check_inband_stage()` 在非 debug 构建中是空函数；
2. 但底层行为仍然存在：oob 上下文会去拿 `its->lock`。如果该锁
   恰好在 in-band 上下文被持有，oob 抢占后会自旋等待，理论上可能
   造成 oob 长时间停顿甚至死锁；
3. 上游 `v6.18.y-dovetail` 的 `irq-gic-v3-its.c` 与 QLI 2.0 完全一致，
   说明这是上游现状，不是 QCOM BSP 或我们的补丁引入的；
4. QEMU 中仅表现为一条调试信息，功能正常（latency、switchtest 通过）。

建议：板级验证时，如果客户硬件使用 PCIe MSI 设备（Wi-Fi、NVMe 等），
把这一项列入观察清单；真正修复需要把 ITS 的锁改成 `hard_spinlock_t`
并审查 `its_wait_for_range_completion()` 的忙等行为，属于独立工作项，
不在本次 deferred-replay 结论内。

> 注意：结果 B 中该告警会设置 `irq_pipeline_oopsing=true`，
> 从而关闭后续所有 pipeline 调试检查。因此评估 deferred replay 时
> 以结果 A（virtio-mmio）为准；结果 B 发生前的启动阶段调试仍然有效，
> 也没有出现任何 deferred replay 相关告警。

## 7. 板级 bring-up 检查清单（硬件到货后）

QEMU 不能完全替代真实 GICv3 与固件行为，板上第一轮验证建议：

1. `dmesg | grep -i "irq pipeline"`：
   - 应出现 `IRQ pipeline enabled` 和
     `IRQ pipeline: high-priority Xenomai stage added.`；
   - **不应**出现 `hard irqs on posting`、`-EPERM`、`Spurious percpu IRQ`；
2. `cat /proc/interrupts`：观察 arch timer（PPI 14 / `arch_timer`）计数
   在各 CPU 上是否持续增长；若某 CPU 计数停滞，说明 tick 被丢弃；
3. `latency -P 99 -T 300`：确认无 overrun、max 在预期范围；
4. 多核压力场景（CPU 满载 + 网络 + 存储 I/O）下重复 latency；
5. 如需深度排查，临时启用 `CONFIG_DEBUG_IRQ_PIPELINE=y` 复测，
   但不要用于性能测试；
6. 如果客户硬件使用 PCIe MSI 设备（Wi-Fi、NVMe、以太网等），
   关注 §6.2 的 ITS/oob 锁问题：生产配置下不会打印，但理论上存在
   oob 等待 in-band `its->lock` 的风险。可先用
   `CONFIG_DEBUG_IRQ_PIPELINE=y` 复现确认，再评估是否需要把
   ITS 锁改为 `hard_spinlock_t`。

## 8. 参考

- 1.8 根因与修复：`notes/debug/dovetail-boot-hang-irq-pipeline-analysis.md`
- 1.8 补丁：`meta-qcom-xenomai` tag `v0.3`，
  `recipes-kernel/linux/linux-qcom-custom-dovetail/patches/0176-irq-fix-deferred-IRQ-replay-when-QCOM-GIC-enforces-i.patch`
- QLI 2.0 补丁系列：`meta-qcom-xenomai/recipes-kernel/linux/linux-qcom-dovetail/patches/`
  （`0022`、`0111`、`0160`）
- 上游：`https://gitlab.com/Xenomai/linux-dovetail/-/tree/v6.18.y-dovetail`
