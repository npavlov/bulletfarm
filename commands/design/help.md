Read the full-flow design or save a revision while it is awaiting approval.

    bulletfarm [--city DIR] [--rig NAME] design RUN [--json]
    bulletfarm [--city DIR] [--rig NAME] design RUN --file DESIGN --if-sha256 DIGEST [--json]

Use the sha256 from the read response to avoid overwriting intervening edits.
Approval rechecks the saved file against the confirmed project profile.
