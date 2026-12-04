    bulletfarm --city CITY --rig RIG worktree list-stale [--json]
    bulletfarm --city CITY --rig RIG worktree clean-stale

A stale assignment has an owned run or unit checkout and a closed convoy
in the selected rig. Cleanup checks the live convoy again, cleans its units
first and retains checkouts with local changes or unpushed commits.
