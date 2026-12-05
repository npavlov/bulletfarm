    bulletfarm --city CITY --rig RIG worktree list-stale [--json]
    bulletfarm --city CITY --rig RIG worktree clean-stale

A stale feature assignment has an owned run or unit checkout, a closed convoy
and a recorded PR/MR that the forge confirms is merged. The change must still
match the recorded URL, source, target and published head. Open, unmerged,
mismatched and unknown states are retained. Cleanup cleans units first and
retains checkouts with local changes or unpushed commits. Explicit abort is
the separate retirement path for abandoned changes.
