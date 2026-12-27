bulletfarm review URL [--force] [--full] [--dry-run] [--json]
bulletfarm review --order review-NAME NUMBER [--force] [--full] [--dry-run] [--json]
bulletfarm review --order review-NAME --dry-run [--json]
bulletfarm review [--order review-NAME] --settings JSON --dry-run [--json]

Request an immediate Code Review of an open change in a watched repository.
A started review prints its run ID, the one `bulletfarm show` and the panel
open. A change that is being reviewed, or whose current head (or an earlier
one) was already reviewed, is skipped with the existing run named; --force
starts another review of a reviewed change. An active review is never
duplicated: abort it first. The answer says whether the findings will be posted
on the change or only recorded, by the order's mode (`post` or `report`).
When the earlier review was of another head, the new one checks its findings
and reviews what changed since; --full reviews the whole change again (see
docs/witness.md, "A review after an earlier one").
Preview a single request or the changes the named watch would select on its
next sweep.
With --settings, preview automation settings that are not saved yet (the same
JSON as `order create --settings`); nothing is written to the city.
