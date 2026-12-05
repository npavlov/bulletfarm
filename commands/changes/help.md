Show files changed in one run's owned worktree.

Usage:
  bulletfarm [--city DIR] [--rig NAME|PATH] changes RUN [--path PATH] [--json]

Includes commits after the recorded implementation baseline, staged and
unstaged edits, and untracked files. With --path, also prints that file's
patch. This command never creates or modifies a worktree.
