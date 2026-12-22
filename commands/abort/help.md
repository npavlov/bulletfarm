Usage: bulletfarm abort RUN [--json]

Abort one active feature, Code Review intake or Manual QA run. Supply the review
bead or workflow ID for Code Review, or the QA run ID for a manual check. The
command stops assigned sessions and previews, and reports any checkout it
retained because its work still needs saving. When a checkout is already gone,
as after a lost city, abort keeps its branch if origin does not have its
commits, and names it (`keptBranches` with --json). Repeating an abort is safe.

Git-ignored files that the project profile's commands produced do not hold a
checkout. Any other file does: it is named on stderr, and in `retainedReasons`
with --json.

A run whose change is already published, although its gate stopped before it
recorded that or closed the run, is finished, not aborted (`alreadyPublished`,
`proposalUrl`, `publishedHead`). When origin or the forge cannot say whether an
interrupted publication got through, abort stops the work and asks you to run
it again.

A rework or an update of a run with a published change is aborted alone. The
run is finished again at its published revision (`abortedRound`,
`publishedHead`), keeps its checkouts, and can be reworked again. Commits and
uncommitted files of the aborted round move to local branches named
`bulletfarm/aborted/RUN/...` (`savedBranches`). Repeating abort on a run that an
older version aborted during a rework finishes it the same way.
