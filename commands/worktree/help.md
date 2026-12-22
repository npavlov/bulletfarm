    bulletfarm --city CITY --rig RIG worktree list-stale [--json]
    bulletfarm --city CITY --rig RIG worktree clean-stale

A stale feature assignment has an owned run or unit checkout, a closed convoy
and a recorded PR/MR that the forge confirms is merged. The change must still
match the recorded URL, source, target and published head. Cleanup cleans
units first.

Runs whose change is open, unmerged, mismatched or unknown are not stale:
clean-stale prints `Retained run ID: reason` for each and still exits 0. A
listed checkout that has to stay (local changes, unpushed commits) exits 1
with the reason. Explicit abort is the separate retirement path for abandoned
changes.

list-stale marks each checkout that cleanup would keep with its reason
(`kept_reason` with --json): local files, ignored files that no profile command
produced, a tip with no remote copy, or a kept unit, which keeps its run
checkout too.
