bulletfarm review URL [--force] [--dry-run] [--json]
bulletfarm review --order review-NAME NUMBER [--force] [--dry-run] [--json]
bulletfarm review --order review-NAME --dry-run [--json]
bulletfarm review [--order review-NAME] --settings JSON --dry-run [--json]

Request an immediate Code Review of an open change in a watched repository.
Force allows a new review of a previously reviewed change. Preview a single
request or the changes the named watch would select on its next sweep.
With --settings, preview automation settings that are not saved yet (the same
JSON as `order create --settings`); nothing is written to the city.
