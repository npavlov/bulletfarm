Usage: bulletfarm show RUN [--progress-only] [--city DIR] [--rig RIG] [--json]

Read the selected feature, Manual QA or Code Review run. Show its lifecycle
stages on one line (✓ done, ▶ now, ◆ waiting for you, ✗ blocked or failed,
· pending), the confirmed current step, what it waits for, who can advance it,
the agent session holding the step, and the last transition. A step that
finished failed is named with its attempts and last gate, and its stage shows
the gate's error. When `bulletfarm resume` can continue the run, a Resume
line says what it runs and whether that spends tokens. When a gate refused
the last attempt and waits for you, a Gate decision line names it and the `retry-gate` and
`skip-gate` commands that decide it. A blocked run's "Can advance" names what
continues it now: resume, the pending gate, or abort.
A feature whose final gate ran its checks lists each command it ran with its
result, what each final check verifies, why one was skipped and which passed
in an earlier gate on the same files and did not run again, then each
acceptance criterion: verified, with the command and tests that verified it;
left to Manual QA, with the reason; or not recorded, when no receipt says what
verified it.
A finished feature also says how many commits its target branch is ahead,
whether they change the run's files, that the verification belongs to the older
base, and whether `bulletfarm update` can start. It is read when you ask;
unknown comes with the reason.
Acceptance criteria you changed in a rework are listed with their originals.
A failed Code Review names what ended it on its Failure line. One of a run's
own draft names the `review-fixes` command that sends its findings to rework.
Include type-specific plans, evidence and verified findings, plus units,
recorded gate attempts, token total and published PR or MR when applicable.
The control center service can be stopped. Use --progress-only to skip reading
the design document.
