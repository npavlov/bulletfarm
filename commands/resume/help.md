Continue a feature run from where it stopped, after fixing the cause.

    bulletfarm [--city DIR] [--rig NAME] resume RUN [--json]

A run that dispatch recorded but did not start is started from its recorded
spec, flow and starting commit (the same as `dispatch --resume RUN`).

A run whose current workflow ended with a failed step keeps its run branch,
worktree, starting commit and finished work. Gas City cannot reopen a finished
workflow, so resume starts a new one with only the work still to do and makes
it the run's current workflow:

- The agent work of the failed step already passed its gate and only
  publication failed (a forge setting, the full checks, the push): the
  publication gate runs again on that verified revision. No agent works and
  no tokens are spent. If the run branch moved since, resume refuses and
  names the verified revision to restore.
- Integrate failed before its work was verified: the Integrator merges the
  passed units again. Test failed (direct): the Tester checks the passing Solo
  revision again, or Solo works first when you corrected the run since
  (`bulletfarm correct`). Clarify failed (direct): Solo implements the spec
  without asking questions.
- Solo failed (direct): when its last attempt left finished, committed work, as
  after a missing program stopped its gate, the gate checks that work first and
  Solo works only if the gate refuses. Otherwise Solo implements the spec
  again. No questions are asked again.
- A unit was blocked or failed (full): the design and the passed units stay and
  only that unit starts again. When its last attempt left finished, committed
  work, the gate checks it first and an agent works only if the gate refuses.
  When a test showed a defect, the Hand works again, then the Tester. The units
  that need it and the integration follow. Units it needs that left a merge
  conflict: resolve and commit the merge in the named worktree first.
- Planning failed: the Architect writes a new design revision. Design review
  failed: an independent reviewer reviews the same design again, or the
  Architect revises it first when you corrected the run since.
- The design was returned, by its review or by you, and the Architect's next
  revision was never queued: resume queues that revision, once.

- The change was published and the run was never closed: resume closes it, and
  no agent works. If the worktree changed since, the failed step's own case
  above applies.
- Updating from the target branch failed (`bulletfarm update`): when the run
  worktree holds a committed merge the gate has not refused, such as one you
  finished or repaired by hand, the publication gate checks and publishes it
  with no agent. Otherwise the Integrator (full) or Solo (direct) finishes or
  repairs the merge.

Except where no agent works, these start agent work and spend tokens. A draft is opened only by the
publication gate, and never a second one for the same branch. Abort the run
instead to discard it.

With --json: `run_id`, `phase`, `resumed` (start, publish, integrate, unit,
solo, test, merge, replan or review), `resumed_step`, `spends_tokens` and `summary`.
