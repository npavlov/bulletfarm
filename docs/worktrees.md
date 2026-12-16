# Run and unit worktrees

Pipeline steps source `lib/worktree.sh`. Dispatch fetches the target branch,
resolves its commit and records `bf.target` and `bf.start_commit` in the initial
run convoy before preparing a spec or creating a checkout. With the resolved rig
directory, worktree base, run ID, target branch and recorded commit, call
`bf_worktree_run RIG BASE RUN DEFAULT_BRANCH START_COMMIT`. The helper creates
`bulletfarm/run-RUN` at that immutable commit in `BASE/RUN/run` and prints the
assigned worktree path. Resuming reuses the recorded start even after origin
moves. The implementation base and published PR/MR head are separate fields.
A legacy run without a start commit is refused rather than assigned a guessed
origin. An intentional target update may merge a newer target commit while
retaining the original `bf.start_commit`.

After the design has been committed on the run branch, call
`bf_worktree_unit RIG BASE RUN UNIT` for each unit. Each Hand starts on
`bulletfarm/unit-RUN/UNIT` at the current run commit, in its own
`BASE/RUN/units/UNIT`. Repeating creation returns the existing assignment
without resetting its edits or commits. Existing paths must belong to the
expected repository and branch. Run and unit IDs use lowercase letters,
digits and hyphens and start with a letter or digit.

Explicit abort is the retirement path for an abandoned run. After abort, or
after the stale sweep confirms a merged change, call
`bf_worktree_remove RIG BASE RUN UNIT` for each unit, then
`bf_worktree_remove RIG BASE RUN`. Cleanup checks ownership, all working-tree
changes (including untracked and ignored files) and whether an origin tracking
ref contains the current tip. If anything needs saving, it leaves the checkout
in place with a diagnostic. A successful cleanup removes the assigned worktree
and its local branch.

To bring in the latest changes from origin, call
`bf_worktree_update CITY RIG_NAME RIG BASE RUN DEFAULT_BRANCH STEP_BEAD FLOW`
with a stable source bead for that update. A clean merge runs the profile's
build, lint, typecheck and test commands. A conflict attaches the
`bulletfarm-update` formula to the source bead, routing resolution to the
Integrator in a full run or Solo in a direct run. The caller waits for the
workflow verdict. The check requires both original commits in the resolved
history, a clean index and working tree, and passing project checks.

`bulletfarm --city CITY --rig RIG worktree list-stale --json` lists feature
assignments only after their recorded PR/MR is confirmed merged. Publishing a
draft, closing the convoy, or approving an open change is not enough. The sweep
checks the recorded URL, source branch, target branch and published head on
GitHub or GitLab. Missing provenance, a mismatched change, an open or
closed-unmerged state, and an unavailable forge all retain the worktree.

Use `worktree clean-stale` to recheck live convoy and forge state and apply the
same cleanup safeguards. Active runs, unmerged changes and unrelated checkouts
are left alone: cleanup prints `Retained run ID: reason` for each closed run
whose change is not merged, and succeeds. Only a listed checkout that cannot be
removed (local files, a tip with no remote copy) fails it with exit 1 and the
reason. A run without a checkout is skipped. Other closed convoy types without feature metadata keep the legacy
stale-cleanup behavior.

### Local terminal

`bulletfarm terminal RUN` attaches the current host terminal to a plain tmux
session in the run worktree; `--open shell|claude|codex|ide` first opens a
window (or a desktop IDE) there (`bulletfarm terminal --help`).

In the local panel, open the feature and select **Terminal**. The tab shows
the same tmux session in the browser: Shell, Claude Code and Codex open a new
window in it, Open IDE opens the desktop IDE on the worktree folder, and Open
in host terminal opens Terminal on macOS or the local terminal emulator on a
graphical Linux desktop. The tab names the session and gives the `tmux attach`
command for a host shell. Closing the tab detaches only; the session and its
windows keep running.

The browser terminal is served only to the local identity on a loopback
connection. The service checks the request peer and Host, then the caller's
identity: a paired device is refused, even through a local proxy. The panel
first asks for a one-time token with a same-origin POST; the WebSocket must
present it within 30 seconds, for that run, from a page whose `Origin` is the
control center itself. The server attaches a tmux client under a
pseudo-terminal and ends that client when the socket closes. MCP has no
terminal tool. The worktree is validated by the pack before tmux starts.

To watch an agent, open **Agents**, choose its session and open its local
terminal, or run `bulletfarm --rig RIG agents attach SESSION` on the host.
The viewer attaches read-only to the selected agent's existing tmux session.
It verifies the city's socket, session ID and city path before attachment.

The panel's **Health › Maintenance** tab at `/#/health/maintenance` lists stale
worktrees for the service's configured rig and asks before cleanup.
The MCP tools are `list_stale_worktrees` and `clean_stale_worktrees`.
Both surfaces run the same pack commands and ownership checks as the CLI.

## Run previews

Open a feature under **Runs**, or `/#/runs/RUN-ID/environment`. On its
**Local build** tab, select **Start local build**. It starts only while the run
is open; a finished run shows why instead. When the build passes its
profile health check the panel shows the running state and recent log
lines. **Open local build** opens its isolated URL on the host. A paired
device can start, inspect and stop the build and see the host URL.

```bash
bulletfarm --rig RIG env start RUN --json
bulletfarm --rig RIG env status RUN --json
bulletfarm --rig RIG env stop RUN --json
```

The equivalent MCP tools are `start_run_environment`,
`get_run_environment` and `stop_run_environment`. Each takes the run
`id`. A repeated start returns the same instance. Stopping the build
runs the profile stop command and removes the preview data directory.

A preview supervisor also stops its instance when the run's convoy closes
or the control center restarts. A failed read of the convoy keeps the
preview running until the supervisor can verify closure.
