Start a full-flow run from a spec folder in the rig, a Markdown file, or a link.

    bulletfarm [--city DIR] [--rig NAME] dispatch SPEC [--mode manual|automatic] [--max-hands N] [--json]
    bulletfarm [--city DIR] [--rig NAME] dispatch --resume RUN [--json]

Manual mode waits for review of design.md. Automatic mode dispatches a valid
design immediately. The default is manual with a cap of four Hands. Both
modes use the default branch configured for the rig and include the Tester.
A startup failure after run creation prints the ID to resume.
