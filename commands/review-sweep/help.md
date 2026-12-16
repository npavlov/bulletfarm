Run one scheduled Code Review sweep for a city review order.

    bulletfarm review-sweep review-NAME [--json]

An enabled order starts eligible reviews up to its sweep and parallel caps.
A disabled order is skipped. The sweep reads the forge. The review gate owns
posting and labelling. See docs/orders.md for filters and review outcomes.

Run it by hand to check now instead of waiting for the next interval ("Run
now" in the panel). It spends tokens on every review it starts. With --json it
prints the order, a status (started, disabled, paused, busy or limited), a
one-sentence message and the started runs (change number and run id).

The sweep records when it ran and what came of it as the order's last check,
which `bulletfarm order show NAME` prints. A disabled order and a sweep that steps
aside for a running one (busy) record nothing.
