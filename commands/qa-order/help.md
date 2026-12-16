# bulletfarm qa-order

Configure a city AI Manual QA automation. Each `qa-*.toml` order watches one
GitHub repository or GitLab project. An enabled order starts QA only when a
previously observed draft change becomes ready for review.

```
bulletfarm qa-order list [--json]
bulletfarm qa-order list --activity [--json]
bulletfarm qa-order show qa-NAME [--json]
bulletfarm qa-order runs qa-NAME [--limit 1-100] [--json]
bulletfarm qa-order verify qa-NAME [--settings JSON] [--json]
bulletfarm qa-order create qa-NAME --forge github|gitlab --repository OWNER/NAME
bulletfarm qa-order create qa-NAME --settings JSON
bulletfarm qa-order create qa-NAME --file FILE
bulletfarm qa-order edit qa-NAME --settings JSON
bulletfarm qa-order edit qa-NAME --file FILE
bulletfarm qa-order enable qa-NAME
bulletfarm qa-order disable qa-NAME
bulletfarm qa-order remove qa-NAME
```

`list` and `show` end with the automation's last check, scheduled or run by
hand with qa-sweep: when it ran and what came of it (runs started, nothing to
start, failed with the reason, running now, or stopped before it finished).
`--json` has it as `lastCheck`, absent when none is recorded. See
docs/orders.md, "The last check".

`list --activity` adds each automation's last run (time, outcome, run id) and
`runs` lists the QA runs one automation started, newest first. Both are read
by the control center from the rig's beads.

`verify` is a dry run: it lists the open pull or merge requests in the
watched repository and says, for each, whether the next sweep would start QA
on it or why it would skip it (`draft`, `not_seen_as_draft`, `no_transition`,
`already_started`, `no_source_feature`, `ambiguous_source_feature`,
`invalid_change`). It reads the forge, the automation's recorded
observations and the rig's beads; it starts nothing, records no observation,
writes nothing to the forge and spends no tokens. A disabled automation is
assessed as if it were enabled. With `--settings` it previews settings that
are not saved yet under that name; the saved automation's observations count
only while it watches the same repository. With `--json` it prints the order,
`enabled`, `forge`, `host`, `repository`, `rig`, `firstCheck` (no observation
recorded yet), a one-sentence `message` and `changes`: each with `number`,
`title`, `url`, `headSha`, `draft`, `decision` (`start` or `skip`), `cause`,
a sentence `detail` and, to start, the `sourceRunId` it would test. Exit 2
names a setting to fix; exit 1 is a forge or beads failure.

Settings contain `forge`, `repository`, optional `host`, `rig`, `description`,
`interval`, and `timeout`. Creation always saves the automation disabled; edits
preserve its enabled state. Create, edit and enable name the order's rig: none
given means the city's only rig; a city with several rigs needs one, and a rig
that is not bound is refused with exit 2. `list --json` adds `problem` to an
order that cannot run as saved (see docs/orders.md, "The order's rig"). Changes are validated with every other QA order,
then atomically renamed into the city's `orders/` directory.

The same repository may have one Code Review order and one QA order. Duplicate
QA watches for the same forge, host and repository are rejected.
