# Run and unit worktrees

Pipeline steps source `lib/worktree.sh`. With the resolved rig directory,
worktree base, run ID and rig default branch, call
`bf_worktree_run RIG BASE RUN DEFAULT_BRANCH`. The helper fetches the
default branch from origin and creates `bulletfarm/run-RUN` in `BASE/RUN/run`.
It prints the assigned worktree path on stdout.

After the design has been committed on the run branch, call
`bf_worktree_unit RIG BASE RUN UNIT` for each unit. Each Hand starts on
`bulletfarm/unit-RUN/UNIT` at the current run commit, in its own
`BASE/RUN/units/UNIT`. Repeating creation returns the existing assignment
without resetting its edits or commits. Existing paths must belong to the
expected repository and branch. Run and unit IDs use lowercase letters,
digits and hyphens and start with a letter or digit.

On abort or after harvest, call `bf_worktree_remove RIG BASE RUN UNIT` for
each unit, then `bf_worktree_remove RIG BASE RUN`. Cleanup checks ownership,
all working-tree changes (including untracked and ignored files) and whether
an origin tracking ref contains the current tip. If anything needs saving,
it leaves the checkout in place with a diagnostic. A successful cleanup
removes the assigned worktree and its local branch.
