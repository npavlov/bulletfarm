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
origin. An update merges a newer target commit and retains the original
`bf.start_commit`.

After the design has been committed on the run branch, call
`bf_worktree_unit RIG BASE RUN UNIT` for each unit. Each Hand starts on
`bulletfarm/unit-RUN/UNIT` at the current run commit, in its own
`BASE/RUN/units/UNIT`. Repeating creation returns the existing assignment
without resetting its edits or commits. A unit that needs others gets their
verified heads merged by the last of their gates, before its agent starts
([design.md](design.md#dependencies-and-verification)). Existing paths must belong to the
expected repository and branch. Run and unit IDs use lowercase letters,
digits and hyphens and start with a letter or digit.

Explicit abort is the retirement path for an abandoned run. After abort, or
after the stale sweep confirms a merged change, call
`bf_worktree_remove RIG BASE RUN UNIT` for each unit, then
`bf_worktree_remove RIG BASE RUN`. Cleanup checks ownership, all working-tree
changes (including untracked and ignored files) and whether an origin tracking
ref contains the current tip. If anything needs saving, it leaves the checkout
in place with a diagnostic. A successful cleanup removes the assigned worktree
and its local branch. When the checkout itself is gone, cleanup forgets git's
record of it and removes the branch if an origin tracking ref contains its tip;
otherwise it keeps the branch, says so and returns 3.

## Update a run from its target branch

`bulletfarm update RUN`, **Update from BRANCH…** on a finished run in the
panel and the `update_run` MCP tool merge the latest target branch into a run
whose PR/MR is still open:

1. The target branch is fetched and merged on top of the published commit, in
   the run's worktree (`bf_worktree_update`). `bf.start_commit` stays; the run
   records `bf.update_base` and `bf.update_target`, and each update keeps a
   `RUN-update-N` record with the profile digest the run had before.
2. A clean merge goes to the publication gate with no agent. When paths
   conflict, the `bulletfarm-update` formula gives the merge to the Integrator
   (full) or Solo (direct), which spends tokens.
3. The gate requires one committed history holding the published commit and the
   target commit, the merged profile and the unchanged accepted design. It runs
   the profile's checks and final checks, then pushes to the same PR/MR and
   refreshes its Verification section. The push only adds commits.

When the merged revision fails its checks nothing is pushed, and the run stops
on a failed step. `bulletfarm resume RUN` gives the merge to the agent. If you
commit a resolution or repair in the run's worktree first, resume sends it to
the gate and no agent works.

An open, aborted or never published run is refused, and so is one whose change
is merged, closed or holds commits the run did not publish. The same goes for
a target branch that carries a profile nobody approved, or that conflicts with
the run's profile or accepted design; the worktree is then left at its
published commit.

`bulletfarm update RUN --check`, `bulletfarm show RUN`, the run's **Next** line,
its Progress and Verification tabs and the `get_run_update` MCP tool say how
many commits the run is behind and which files both sides change. A run that is
behind was verified on an older base: its passed checks say nothing about the
change together with the newer commits, which an update verifies. They also say
what an update does to the project profile, and whether an update and a local
build can start. The check fetches the target branch and reads the change from
the forge when a finished run is opened or the command runs. It is not polled
or stored; the control center keeps an answer in memory for 30 seconds. When
origin cannot be read, how far behind is unknown, with the reason.

After an update, **Changed files** compares the run with the merged target
commit, so other people's changes are not listed as the run's.

## Stale worktrees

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
reason. A run without a checkout is skipped. Other closed convoy types without
feature metadata keep the legacy stale-cleanup behavior.

Git-ignored files hold a checkout too, unless the project profile's own
commands produced them. Bullet Farm knows that from watching the checkout while
it runs `install`, the checks and the final checks (for a gate or for an
agent) and the local build's `install`: a file that appeared then, or that
filled a directory those commands had emptied, is build output, for as long as
nobody changes it. No list of folder names is involved. Any other ignored file,
such as a local settings file, a database, a note, or output of a command
somebody ran by hand, keeps the checkout, and the reason names it. While the
run's terminal is open, new files are not counted as build output, because they
may be yours. A checkout made before this record existed has none, so its
ignored files count as unknown.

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

### Watching an agent

A run's **Agents** tab lists its agents; **Watch** shows a running agent's
console in the browser, and so does the session's page under **Agents**. The
console only shows: the service reads the agent's screen with
`tmux capture-pane` and has no path for input, and a message from the browser
closes the connection. No tmux client is attached, so watching neither resizes
the agent's window nor keeps its session awake. When the agent finishes, the
view says so and keeps the last screen.

It is served as the run terminal is: to the local identity on a loopback
connection only, with a one-time token bound to that agent. Any other device
gets 403, paired or not, and there is no MCP tool.

To use the host's own terminal instead, choose **Open local session** on the
session's page, or run `bulletfarm --rig RIG agents attach SESSION` on the
host. That viewer attaches a read-only tmux client to the agent's existing
session, so Gas City keeps the session awake while it is open. Both verify the
city's socket, session ID and city path first.

The panel's **Health › Maintenance** tab at `/#/health/maintenance` lists stale
worktrees for the service's configured rig and asks before cleanup.
The MCP tools are `list_stale_worktrees` and `clean_stale_worktrees`.
Both surfaces run the same pack commands and ownership checks as the CLI.

## Run previews

Open a feature under **Runs**, or `/#/runs/RUN-ID/environment`. On its
**Local build** tab, select **Start local build**. A finished feature can start
one too, until its change is merged or its worktree is removed; the tab then
says which, and offers no Start. A forge that cannot be read does not prevent
a local build. When the build passes its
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

A build keeps running when its run finishes with a published change. Its
supervisor stops it when the run is aborted or closes without a published
change, when the worktree is removed, or when the control center restarts. A
failed read of the convoy keeps the build running until the supervisor can
verify closure.
