# Watchdog + OOB Starvation Test — RB3 Gen2 Vision Kit

**Date**: 2026-05-25
**Result**: OOB tasks CAN starve in-band for 120+ seconds. Watchdog does NOT fire — Gunyah hypervisor `[gh-watchdog]` is hardware-isolated.

## Test Setup

- Kernel: 6.6.119 `SMP PREEMPT DOVETAIL` (meta-qcom-xenomai Yocto build)
- Watchdog: `CONFIG_QCOM_WDT=y` (enabled, default)
- Watchdog feeders: `[gh-watchdog]` (hypervisor) + `[watchdogd]` (kernel thread)
- Xenomai: Cobalt v3.3.3, userspace at `/usr/xenomai/`

## Manual Test Procedure

### Step 1: Start in-band recorder

```bash
LOG=/var/volatile/test.log; rm -f $LOG
ST=$(date +%s); i=0
while true; do NOW=$(date +%s); echo "ib $i $((NOW-ST))s" >> $LOG; i=$((i+1)); sleep 1; done &
echo "RECORDER=$!"
sleep 3
echo '---OOB_LAUNCH---' >> $LOG
```

### Step 2: Launch 8 high-frequency OOB tasks

```bash
cd /usr/xenomai/bin
export LD_LIBRARY_PATH=/usr/xenomai/lib:$LD_LIBRARY_PATH
for n in 1 2 3 4 5 6 7 8; do ./latency -p 10 -P 99 2>/dev/null & done
echo '---OOB_RUNNING---' >> $LOG
```

> Each `latency -p 10 -P 99` runs at 10µs period with priority 99, consuming
> all available CPU. 8 instances saturate all 8 cores.

### Step 3: Wait (host-side timing)

Wait 120 seconds while OOB tasks starve in-band:

```bash
# On host:
sleep 120
```

### Step 4: Kill OOB and check recovery

```bash
killall -9 latency 2>/dev/null
echo '---OOB_KILLED---' >> $LOG
sleep 15
echo '---RECOVERY_DONE---' >> $LOG
```

### Step 5: Check results

```bash
cat $LOG
```

## Expected Results

```
ib 0 0s
ib 1 1s
ib 2 2s            ← last in-band entry before starvation
---OOB_LAUNCH---
---OOB_RUNNING---
                    ← ~120s gap — in-band completely frozen
---OOB_KILLED---
---RECOVERY_DONE---  ← in-band recovered after OOB stopped
```

**In-band recorder is starved for ~120 seconds. Board does NOT reboot. Watchdog does NOT fire.**

## Why Watchdog Survives

```
User-space (Linux)
  ├── OOB tasks (Xenomai, priority 99) — can starve in-band
  ├── [watchdogd] kernel thread — pets QCOM WDT via hypercall
  └── in-band tasks — starved during OOB saturation

Hypervisor (EL2, Gunyah)
  └── [gh-watchdog] — runs independently, NOT a Linux thread
       pets hardware watchdog timer
       not affected by Linux scheduling

Hardware
  └── Watchdog timer — 11s bark, fed by gh-watchdog
```

The `[gh-watchdog]` thread shown in `ps` is actually a Gunyah hypervisor
vCPU thread running at EL2. Linux cannot preempt or delay it. This is the
ultimate watchdog feeder — immune to any Linux-level CPU starvation.

## Key Files

| File | Purpose |
|------|---------|
| `/sys/devices/platform/hypervisor/hypervisor:qcom,gh-watchdog` | Watchdog device |
| `/sys/bus/platform/drivers/gh-watchdog/` | Watchdog driver |
| No `/dev/watchdog` | QCOM uses hypercall, not standard Linux watchdog |

## Watchdog Runtime Status

```bash
ps aux | grep watchdog
# → [gh-watchdog]  ← hypervisor, cannot be killed
# → [watchdogd]    ← kernel thread, cannot be killed

# No runtime disable possible — watchdog is hypervisor-level
```
