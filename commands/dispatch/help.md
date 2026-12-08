Start a feature run from a spec folder in the rig, a Markdown file, or a link.

    bulletfarm [--city DIR] [--rig NAME] dispatch SPEC [--flow full|direct] [--mode manual|automatic] [--no-tester] [--questions ask|assume] [--json]
    bulletfarm [--city DIR] [--rig NAME] dispatch --resume RUN [--json]

Both modes require an independent review of the exact design.md revision.
Automatic mode dispatches after that review passes; Manual mode then waits for
approval. The default is manual. Full flow assigns Backend, Frontend, Fullstack
or Security to each unit and engages a Tester where the design calls for independent
verification. Direct flow sends the spec to Solo and includes a Tester
unless the operator chooses --no-tester. Both record the rig’s target branch
and its resolved starting commit before creating the worktree. A later target
move does not change that origin; an intentional update is a separate merge.
Before the design (full) or the code (direct), the Architect or Solo may ask up
to five questions whose answers change the design (--questions ask, the
default). With none the run continues at once; otherwise it waits for
`bulletfarm answer`. --questions assume skips the step: the agent records its
assumptions instead. Revisions and rework never ask again.
Dispatch records no run when preflight fails or the target branch does not
carry the confirmed .bulletfarm/profile.toml; it names only the failing check.
A startup failure after run creation names the run, to resume with `bulletfarm resume RUN` (or --resume) or
discard with bulletfarm abort. Legacy runs without recorded starting
provenance cannot be resumed.
