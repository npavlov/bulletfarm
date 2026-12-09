Usage: bulletfarm show RUN [--progress-only] [--city DIR] [--rig RIG] [--json]

Read the selected feature, Manual QA or Code Review run. Show its lifecycle
stages on one line (✓ done, ▶ now, ◆ waiting for you, ✗ blocked or failed,
· pending), the confirmed current step, what it waits for, who can advance it,
the agent session holding the step, and the last transition. A step that
finished failed is named with its attempts and last gate, and its stage shows
the gate's error. When `bulletfarm resume` can continue the run, a Resume
line says what it runs and whether that spends tokens. When a gate stopped and
waits for you, a Gate decision line names it and the `retry-gate` and
`skip-gate` commands that decide it. A blocked run's "Can advance" names what
continues it now: resume, the pending gate, or abort.
A feature whose final gate ran its checks lists each command it ran with its
result, what each final check verifies, why one was skipped and what was left
to Manual QA.
Include type-specific plans, evidence and verified findings, plus units,
recorded gate attempts, token total and published PR or MR when applicable.
The control center service can be stopped. Use --progress-only to skip reading
the design document.
