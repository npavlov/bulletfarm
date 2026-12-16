Usage:
  bulletfarm [--city DIR] [--rig NAME|PATH] checks [RUN] [--json]

Read the project's CI results from the forge for the revision a run published.

With RUN, lists every check of that exact revision: its result, whether the
forge requires it, and its link. Without RUN, lists the 40 most recently
finished feature runs with one state each.

States: Checks failing, Checks running, Checks passed, Checks skipped (every
check was skipped), No checks reported, and Checks unknown with the reason,
such as a missing permission or a rate limit. Unknown is never shown as passed.

This is live forge state: nothing is stored, and Bullet Farm neither waits for
the CI nor starts it. To send failures back to the pipeline, run
`bulletfarm rework RUN --note TEXT --failing-checks`.

Exit 0 when the results were read or are unknown, 1 when the run cannot be read.
