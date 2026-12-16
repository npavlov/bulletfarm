# bulletfarm qa-sweep

```
bulletfarm qa-sweep qa-NAME [--json]
```

Run one sweep of an enabled QA order. The first observation establishes state;
a change already ready for review is not dispatched. A previously observed
draft becoming ready starts Manual QA for the matching finished feature at its
pinned published revision. Repeat delivery for the same change and revision is
deduplicated. Disabled orders do not contact the forge.

Run it by hand to check now instead of waiting for the next interval ("Run
now" in the panel). Every QA run it starts spends tokens. With --json it prints
the order, a status (started, disabled or busy), a one-sentence message and
the started runs (change number and QA run id).

The sweep records when it ran and what came of it as the order's last check,
which `bulletfarm qa-order show NAME` prints. A disabled order and a sweep that steps
aside for a running one (busy) record nothing.
