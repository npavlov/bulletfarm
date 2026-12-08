Usage: bulletfarm status [--finished | --features-only [--include-completed]] [--city DIR] [--rig RIG] [--json]

List active Feature, AI Manual QA and Code Review runs and their progress in the selected rig.
Each row identifies the run source and its state: the confirmed current step, such
as "Design approval", "Gate decision" (a gate waits for you to retry or skip it)
or "Integrate failed". Older runs without metadata are marked
legacy; gc's internal unit and crew convoys are never listed.
Use --finished for the Harvest: closed Feature, AI Manual QA and Code Review runs,
newest first.
Use --features-only to list only feature pipeline roots. Add --include-completed
when selecting a finished feature's published revision for AI Manual QA.
