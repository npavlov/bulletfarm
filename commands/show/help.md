Usage: bulletfarm show RUN [--progress-only] [--city DIR] [--rig RIG] [--json]

Read the selected feature, Manual QA or Code Review run. Show its lifecycle
stages on one line (✓ done, ▶ now, ◆ waiting for you, ✗ blocked or failed,
· pending), the confirmed current step, what it waits for, who can advance it,
and the last transition.
Include type-specific plans, evidence and verified findings, plus units,
recorded gate attempts, token total and published PR or MR when applicable.
The control center service can be stopped. Use --progress-only to skip reading
the design document.
