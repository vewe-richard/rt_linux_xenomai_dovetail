# Dovetail Boot Hang — IRQ Pipeline Analysis

> **✅ RESOLVED (2026-05-27, delivered in v0.3)**
>
> Two independent causes:
> 1. **`CONFIG_PROVE_LOCKING=y` (selects `CONFIG_LOCKDEP`)** — incompatible with the
>    Dovetail pipeline and causes the boot hang. Customer confirmed removing it makes the
>    kernel boot. Xenomai's kconf-checklist recommends `CONFIG_LOCKDEP=n`; v0.3's
>    `xenomai.cfg` sets it.
> 2. **QCOM GICv2/v3 enforces `irqctx` on all IRQs** (`irqd_set_handle_enforce_irqctx()`),
>    so `handle_irq_desc()` returns `-EPERM` during deferred in-band replay because
>    `is_hardirq()` was false while `IRQS_DEFERRED` was still set. This silently dropped
>    all deferred percpu IRQs including arch_timer PPI. Fixed by **patch 0176**
>    (`irqdesc.c` + `chip.c`, three changes) in the delivered layer.
>
> The "Open Questions / Next Steps" sections below are the pre-resolution analysis,
> kept for reference.

Date: 2026-05-26 (initial analysis), 2026-05-27 (LOCKDEP discovery)

## Symptom

Kernel `6.6.119-qli-1.8` + Dovetail patches + Xenomai Cobalt (via `prepare-kernel.sh`):

- Builds successfully (patches 0174/0175/0178 removed for prepare-kernel, patch 0022 comment fix applied)
- Boot hangs after SMP bringup: `smp: Brought up 1 node, 8 CPUs` then CPU feature detection completes, then silent hang
- `initcall_debug` shows no further initcalls — system fully stuck

## The WARNING

Boot log captured on CPU1 during secondary CPU bringup (first idle entry):

```
[    0.905176][    C1] ------------[ cut here ]------------
[    1.069977][    C1] hard irqs on posting IRQ14 to Linux
[    1.075369][    C1] WARNING: CPU: 1 PID: 0 at /kernel/irq/pipeline.c:596 irq_post_stage+0xd0/0x108
[    1.075383][    C1] Modules linked in:
[    1.075388][    C1] CPU: 1 PID: 0 Comm: swapper/1 Not tainted 6.6.119-qli-...-dirty #1
[    1.075393][    C1] Hardware name: SECO SOM-SMARC-QCS6490 (E81) with Qualcomm QCS6490 (DT)
[    1.075395][    C1] IRQ stage: Linux
```

### Call Trace

```
irq_post_stage+0xd0/0x108        ← WARNING fires here
handle_oob_irq+0x154/0x1c4
handle_percpu_devid_irq+0x58/0x1e0
handle_irq_desc+0x50/0x68
arch_do_IRQ_pipelined+0x44/0x6c
sync_current_irq_stage+0x170/0x260
__inband_irq_enable+0x60/0x74
inband_irq_enable+0x28/0x34
default_idle_call+0xa8/0x19c
do_idle+0x274/0x2f8
cpu_startup_entry+0x34/0x3c
secondary_start_kernel+0x14c/0x16c
__secondary_switched+0xb8/0xbc
```

### What IRQ14 Is

IRQ14 (hwirq=14 on GICv3) maps to **PPI 14 = Non-secure Physical Timer** (ARM arch timer).
This is the **scheduler tick source** — absolutely critical.

## Mechanism (Root Cause Chain)

### Step 1: Hardware IRQ arrives

CPU1 boots. Arch timer fires for the first time. Hardware IRQ enters:
```
handle_irq_pipelined
  → handle_irq_pipelined_prepare()   ← sets PIPELINE_OFFSET (in_pipeline()=true)
  → arch_handle_irq_pipelined()      ← gic_handle_irq()
  → handle_irq_desc(desc14)
  → generic_handle_irq_desc(desc14)
  → desc->handle_irq(desc14)         ← handle_percpu_devid_irq()
```

### Step 2: Deferred to in-band log

In `handle_percpu_devid_irq()`:
- `get_flow_step()`: IRQS_DEFERRED not set, in_pipeline()=true → returns `IRQ_FLOW_START`
- `should_feed_pipeline(IRQ_FLOW_START)` → returns **true**
- Calls `handle_oob_irq(desc14)`
- IRQ14 is NOT an OOB IRQ → `irq_settings_is_oob(desc)` = false
- `handle_oob_irq`: sets `IRQS_DEFERRED`, then `irq_post_stage(&inband_stage, 14)`
- Hard IRQs are **disabled** at this point → no warning, IRQ posted to in-band log

### Step 3: In-band replay with hard IRQs enabled

CPU1 enters idle loop → `inband_irq_enable()` → `__inband_irq_enable()`:
```c
flags = hard_local_irq_save();        // save + disable hard IRQs
unstall_inband_nocheck();
if (stage_irqs_pending(p)) {
    sync_current_irq_stage();         // ← replays deferred IRQs
    ...
}
hard_local_irq_restore(flags);
```

In `sync_current_irq_stage()`, the in-band replay path:
```c
if (stage == &inband_stage) {
    hard_local_irq_enable();          // ← HARD IRQs ON (by design)
    do_inband_irq(desc14);
    hard_local_irq_disable();
}
```

`do_inband_irq(desc14)` → `arch_do_IRQ_pipelined(desc14)` → `handle_irq_desc(desc14)` → `handle_percpu_devid_irq(desc14)`

### Step 4: Flow classification goes wrong

In `handle_percpu_devid_irq()` again:
- `get_flow_step(desc14)`:
  - `irqs_pipelined()` = true
  - `desc->istate & IRQS_DEFERRED` — **this is the key question**

#### Scenario A (likely): IRQS_DEFERRED was cleared

During the first replay iteration, `should_feed_pipeline(desc, IRQ_FLOW_REPLAY)` calls
`irq_clear_deferral(desc)`. Then the normal handler runs, `chip->irq_unmask` does GIC EOI.
Hard IRQs are still enabled at this point (between `hard_local_irq_enable` and
`hard_local_irq_disable`). The GIC may immediately re-deliver the same PPI.

On re-entry, `IRQS_DEFERRED` is already cleared → `get_flow_step` returns `IRQ_FLOW_START`
→ `should_feed_pipeline` returns **true** → calls `handle_oob_irq(desc14)` again.

#### Scenario B: Initial misclassification

If `IRQS_DEFERRED` wasn't set before the IRQ reached the in-band log (unlikely since
`handle_oob_irq` always sets it), `get_flow_step` directly returns `IRQ_FLOW_START`.

### Step 5: WARNING fires, IRQ dropped

In `handle_oob_irq(desc14)`:
```c
if (!oob_stage_present() || !irq_settings_is_oob(desc)) {
    desc->istate |= IRQS_DEFERRED;
    irq_post_stage(&inband_stage, 14);    // ← posts to in-band log
}
```

In `irq_post_stage()`:
```c
if (irq_post_check(stage, irq))    // ← WARNING! hard IRQs are ON
    return;                         // ← IRQ is SILENTLY DROPPED!
```

`irq_post_check` calls:
```c
WARN_ONCE(!hard_irqs_disabled(),
    "hard irqs on posting IRQ%u to %s\n", irq, stage->name)
```

**After the WARNING, the IRQ is not posted.** The arch timer event is lost.

### Step 6: System hangs

Without arch timer ticks on CPU1, the scheduler tick stops. Any code waiting for
timers (including early initcalls) hangs. Boot stalls after CPU feature detection.

## LOCKDEP Connection (2026-05-27)

The customer discovered: **disabling `CONFIG_PROVE_LOCKING` (which selects `CONFIG_LOCKDEP`)
makes the kernel boot.**

This makes sense because:

1. `irq_pipeline_debug()` returns true when LOCKDEP is enabled:
   ```c
   // Without LOCKDEP → irq_pipeline_debug() returns false
   // → irq_post_check() returns false without checking hard_irqs_disabled()
   // → IRQ is posted normally, no warning, no drop
   ```

2. LOCKDEP doesn't understand Dovetail's virtual interrupt model:
   - Dovetail: `local_irq_disable()` = stall in-band only, OOB can still preempt
   - LOCKDEP: assumes `local_irq_disable()` = full IRQ disable, no preemption possible
   - This mismatch causes false-positive lock dependency tracking errors

3. LOCKDEP may also be adding overhead/false positives in other pipeline paths
   that contribute to instability.

### Is This a Real Fix or a Workaround?

**It's a partial fix.** Disabling LOCKDEP avoids the WARNING path (because `irq_pipeline_debug()`
returns false, so the `hard_irqs_disabled()` check is skipped), but the underlying
mechanism — `handle_oob_irq` being called with hard IRQs enabled during in-band replay —
still occurs. The IRQ is now successfully posted instead of dropped.

The real fix would be to ensure that:
1. During in-band replay, `handle_oob_irq` is never called (i.e., `get_flow_step` always
   returns `IRQ_FLOW_REPLAY`), OR
2. `irq_post_stage` properly handles the case where hard IRQs are enabled (saving/restoring
   rather than dropping the IRQ)

## Key Code Locations

| File | Function/Line | Role |
|------|--------------|------|
| `kernel/irq/pipeline.c:612` | `irq_post_stage()` | Posts IRQ to stage log; early return on check failure |
| `kernel/irq/pipeline.c:595` | `irq_post_check()` | Checks hard_irqs_disabled; WARNING site |
| `kernel/irq/pipeline.c:1320` | `sync_current_irq_stage()` | Replays deferred IRQs; calls hard_local_irq_enable |
| `kernel/irq/pipeline.c:261` | `__inband_irq_enable()` | Called by inband_irq_enable; triggers sync |
| `kernel/irq/pipeline.c:991` | `handle_oob_irq()` | Routes IRQ to oob or in-band stage |
| `kernel/irq/chip.c:622` | `get_flow_step()` | Classifies IRQ flow (START/PILEUP/REPLAY/FORWARD) |
| `kernel/irq/chip.c:654` | `should_feed_pipeline()` | Decides whether to route through handle_oob_irq |
| `kernel/irq/chip.c:1257` | `handle_percpu_devid_irq()` | Flow handler for per-CPU IRQs (including arch timer) |

### get_flow_step — Upstream vs QCOM Diff

**Upstream (linux-dovetail)**:
```c
return in_pipeline() ? IRQ_FLOW_PILEUP : IRQ_FLOW_REPLAY;
```

**QCOM tree (applied)**:
```c
if (in_pipeline() && hard_irqs_disabled())
    return IRQ_FLOW_PILEUP;
return IRQ_FLOW_REPLAY;
```

The QCOM version adds `hard_irqs_disabled()` check to distinguish PILEUP from REPLAY
when `in_pipeline()` might not be accurate. This is actually a fix, not the cause.

## Kernel Config State

- `CONFIG_DOVETAIL=y`
- `CONFIG_XENOMAI=y`
- `CONFIG_PREEMPT=y`
- `xenomai.state=enabled` in cmdline
- `CONFIG_PROVE_LOCKING=y` → **causes boot hang** (should be =n)
- `CONFIG_LOCKDEP=y` → **should be disabled** for Dovetail kernels
- CPUs 4-7 isolated (nohz_full, rcu_nocbs, isolcpus), CPUs 0-3 housekeeping

## Open Questions

1. **Why does `get_flow_step` return IRQ_FLOW_START during in-band replay?**
   - Theoretically IRQS_DEFERRED should be set → should return IRQ_FLOW_REPLAY
   - Need to verify: is IRQS_DEFERRED being cleared prematurely?
   - Possible: nested re-entry after GIC EOI while hard IRQs still enabled

2. **Is the arch timer (IRQ14) properly configured as OOB when Xenomai is active?**
   - Cobalt installs tick proxy, but the underlying hardware IRQ may not be OOB-marked
   - Need to verify `irq_settings_is_oob()` for arch timer when Cobalt is up

3. **Timing of tick proxy installation vs secondary CPU bringup?**
   - If proxy isn't installed on CPU1 when it first enters idle, arch timer goes
     through normal (non-OOB) path
   - Need to check `pipeline_install_tick_proxy()` call order vs SMP bringup

4. **Are there upstream Dovetail fixes for this pattern?**
   - The linux-dovetail v6.6.y-dovetail branch should be checked for recent fixes
   - Xenomai 3.3.x stable branch may have additional Cobalt integration fixes

## Related Files

- Boot log: `~/kernel_hang.log` on the build machine
- Config: `xenomai.cfg` (customer's kernel config fragment)
- Patches modified: patch 0022 (RCU + pipeline entry), patches 0174/0175/0178 (removed for prepare-kernel)
- Customer: Jonathan, Meyer Elektronik & IT

## Next Steps (when revisiting)

1. Verify with the customer's `xenomai.cfg` what other debug configs are enabled
2. Check if Xenomai/kconfig-checklist explicitly recommends against LOCKDEP
3. Try to reproduce the issue and add tracing to confirm the IRQS_DEFERRED state
   during the replay path
4. Check upstream Dovetail + Xenomai repos for related fixes
5. If needed, propose a code fix for `irq_post_stage()` to handle hard-IRQs-on case
