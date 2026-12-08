Show files changed in one run's owned worktree.

Usage:
  bulletfarm [--city DIR] [--rig NAME|PATH] changes RUN [--path PATH] [--context N|all] [--json]

Includes commits after the recorded implementation baseline, staged and
unstaged edits, and untracked files. Each file shows its added and removed
line counts and its scope: committed, uncommitted (tracked, differs from the
run branch's head) or untracked. The draft PR/MR is built from commits only.
The header names the head commit and branch and the totals.

With --path, also prints that file's patch. --context sets the unchanged lines
around each change (3 to 500, or all; default 3). A patch above 1 MiB is cut
at a whole line and marked truncated with its full line count.

Hands work in their own unit worktrees; their changes appear here after the
integrator merges them into the run branch. This command never creates or
modifies a worktree.
