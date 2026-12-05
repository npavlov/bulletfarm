Usage: bulletfarm status [--features-only [--include-completed]] [--city DIR] [--rig RIG] [--json]

List active Feature, AI Manual QA and Code Review runs and their progress in the selected rig.
Each row identifies the run source; older runs without metadata are marked legacy.
Use --features-only to list only feature pipeline roots. Add --include-completed
when selecting a finished feature's published revision for AI Manual QA.
