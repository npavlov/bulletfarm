Start a feature run from a spec folder in the rig, a Markdown file, or a link.

    bulletfarm [--city DIR] [--rig NAME] dispatch SPEC [--flow full|direct] [--mode manual|automatic] [--no-tester] [--json]
    bulletfarm [--city DIR] [--rig NAME] dispatch --resume RUN [--json]

Manual mode waits for review of design.md. Automatic mode dispatches a valid
design immediately. The default is manual. Full flow assigns Backend, Frontend or Fullstack
to each unit and engages a Tester where the design calls for independent
verification. Direct flow sends the spec to Solo and includes a Tester
unless the operator chooses --no-tester. Both use the rig’s default branch.
A startup failure after run creation prints the ID to resume.
