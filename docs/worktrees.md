# Run and unit worktrees

Pipeline steps source `lib/worktree.sh`. With the resolved rig directory,
worktree base, run ID and rig default branch, call
`bf_worktree_run RIG BASE RUN DEFAULT_BRANCH`. The helper fetches the
default branch from origin and creates `bulletfarm/run-RUN` in `BASE/RUN/run`.
It prints the assigned worktree path on stdout.

After the design has been committed on the run branch, call
`bf_worktree_unit RIG BASE RUN UNIT` for each unit. Each Hand starts on
`bulletfarm/unit-RUN/UNIT` at the current run commit, in its own
`BASE/RUN/units/UNIT`. Repeating creation returns the existing assignment
without resetting its edits or commits. Existing paths must belong to the
expected repository and branch. Run and unit IDs use lowercase letters,
digits and hyphens and start with a letter or digit.

On abort or after harvest, call `bf_worktree_remove RIG BASE RUN UNIT` for
each unit, then `bf_worktree_remove RIG BASE RUN`. Cleanup checks ownership,
all working-tree changes (including untracked and ignored files) and whether
an origin tracking ref contains the current tip. If anything needs saving,
it leaves the checkout in place with a diagnostic. A successful cleanup
removes the assigned worktree and its local branch.

To bring in the latest changes from origin, call
`bf_worktree_update CITY RIG_NAME RIG BASE RUN DEFAULT_BRANCH STEP_BEAD FLOW`
with a stable source bead for that update. A clean merge runs the profile's
build, lint, typecheck and test commands. A conflict attaches the
`bulletfarm-update` formula to the source bead, routing resolution to the
Integrator in a full run or Solo in a direct run. The caller waits for the
workflow verdict. The check requires both original commits in the resolved
history, a clean index and working tree, and passing project checks.

`bulletfarm --city CITY --rig RIG worktree list-stale --json` lists assignments
whose convoy is closed. Use `worktree clean-stale` to recheck their live state
and apply the same cleanup safeguards. Active runs and unrelated checkouts are
left alone. A cleanup that retains local work reports its path and exits 1.

### Local terminal

`bulletfarm terminal RUN` attaches the current host terminal to a plain tmux
session in the run worktree. In the local panel, open the feature, select **Terminal**,
then choose **Open host terminal**. The service opens Terminal on macOS
or the local terminal emulator on a graphical Linux desktop. On a headless
host, use the CLI from your host shell. The terminal route checks the request
peer and host, and the worktree is validated before tmux starts.

To watch an agent, open **Agents**, choose its session and open its local
terminal, or run `bulletfarm --rig RIG agents attach SESSION` on the host.
The viewer attaches read-only to the selected agent's existing tmux session.
It verifies the city's socket, session ID and city path before attachment.

The panel's **Maintenance** page at `/#/settings/maintenance` lists stale
worktrees for the service's configured rig and asks before cleanup.
The MCP tools are `list_stale_worktrees` and `clean_stale_worktrees`.
Both surfaces run the same pack commands and ownership checks as the CLI.

## Run previews

Select an active feature under **Features**, or open `/#/features/RUN-ID`. Under
**Local build**, select **Start preview**. When the build passes its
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
