Start a feature run from a spec folder in the rig, a Markdown file, or a link.

    bulletfarm [--city DIR] [--rig NAME] dispatch SPEC [--flow full|direct] [--mode manual|automatic] [--max-hands N] [--no-tester] [--json]
    bulletfarm [--city DIR] [--rig NAME] dispatch --resume RUN [--json]

Manual mode waits for review of design.md. Automatic mode dispatches a valid
design immediately. The default is manual with a cap of four Hands. Both
modes use the default branch configured for the rig. Full flow plans units
and integrates them. Direct flow sends the spec straight to Solo. Both
include the Tester by default; --no-tester skips that step.
A startup failure after run creation prints the ID to resume.
