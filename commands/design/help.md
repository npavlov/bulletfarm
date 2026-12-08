Read the full-flow design or save a revision while it is awaiting approval.

    bulletfarm [--city DIR] [--rig NAME] design RUN [--json]
    bulletfarm [--city DIR] [--rig NAME] design RUN --file DESIGN --if-sha256 DIGEST [--json]

Use the sha256 from the read response to avoid overwriting intervening edits.
An edit is checked against the plan rules before it is written: a refused
edit leaves design.md unchanged. A saved edit starts its independent review;
only a reviewed revision can be approved. Saving the unchanged design starts
the review of a revision that never passed one. Approval rechecks the saved
file against the run's confirmed project profile.
