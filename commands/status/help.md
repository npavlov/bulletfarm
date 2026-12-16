Usage: bulletfarm status [--finished | --features-only [--include-completed]] [--city DIR] [--rig RIG] [--json]

List active Feature, AI Manual QA and Code Review runs and their progress in the selected rig.
Each row names the run's type, source, state and who it waits for in the
panel's words, such as "Awaiting approval", "Gate decision" (a gate
refused the last attempt and waits for you to retry or skip it) or "Step failed" (`bulletfarm show` names the step).
Older runs without metadata are marked Legacy run; gc's internal unit and crew
convoys are never listed. A run whose result is recorded (a Code Review whose
workflow ended, a done AI Manual QA) is finished even while it is still open.
Use --finished for the Harvest: closed Feature, AI Manual QA and Code Review runs,
newest first, then the finished runs still open. Its CHECKS column says how the
project's CI judged each published change, read from the forge now; "Checks
unknown" when it was not read. With --json, read them with `bulletfarm checks --json`.
Use --features-only to list only feature pipeline roots. Add --include-completed
when selecting a finished feature's published revision for AI Manual QA.
