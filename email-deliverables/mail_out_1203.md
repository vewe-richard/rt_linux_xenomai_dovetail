Hi William,

I wrote on Tuesday about the QLI 2.0 migration but haven't heard back — I imagine you're busy, or perhaps email isn't the most practical channel on your side.

To keep this short, I only need three things before I can start:

1. Kernel baseline — is your board's kernel based on the QLI 2.0 release (Linux 6.18)? The repository, branch and SRCREV your BSP uses would be enough.
2. Hardware — Marcellinus suggested a local hardware set would be most effective. Happy to agree on what to ship and where.
3. Scope / work packages — whenever they are ready.

Our intended approach is the same as the 1.8 project: take your kernel tree as the base, apply the Dovetail patch series from v6.18.y-dovetail, integrate Xenomai 3.3 Cobalt, and validate on your hardware once it is available.

Best regards,
Jiang
