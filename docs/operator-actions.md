# Operator actions in the CLI

Each command below follows `bulletfarm`. Use `bulletfarm VERB --help` for
optional flags and `--city DIR` or `--rig NAME` to select a project.

| HTTP operation | CLI command |
|---|---|
| `listAgents` | `agents list` |
| `getAgent` | `agents show SESSION` |
| `stopAgent` | `agents stop SESSION` |
| `openAgentTerminal` | `agents attach SESSION` |
| `createAgentConsole` | `agents attach SESSION --json` |
| `streamAgentConsole` | `agents attach SESSION` |
| `listRunAgents` | `agents list --run RUN` |
| `dispatchRun` | `dispatch SPEC` |
| `resumeRun` | `resume RUN` |
| `listRuns` | `status` |
| `getRun` | `show RUN` |
| `getRunChanges` | `changes RUN --path PATH --context N` |
| `getRunChecks` | `checks RUN` |
| `listRunChecks` | `checks` |
| `getRunDesign` | `design RUN` |
| `editRunDesign` | `design RUN --file DESIGN --if-sha256 DIGEST` |
| `approveRunDesign` | `approve RUN` |
| `sendBackRunDesign` | `send-back RUN --note TEXT` |
| `getRunQuestions` | `questions RUN` |
| `answerRunQuestions` | `answer RUN --answer ID=TEXT --defaults --spec PATH=FILE` |
| `correctRun` | `correct RUN --answer ID=TEXT --note TEXT --spec PATH=FILE` |
| `abortRun` | `abort RUN` |
| `retryGate` | `retry-gate RUN ITERATION` |
| `skipGate` | `skip-gate RUN ITERATION --reason TEXT` |
| `reworkRun` | `rework RUN --note TEXT --light --criterion TEXT --becomes TEXT --failing-checks` |
| `getRunUpdate` | `update RUN --check` |
| `updateRun` | `update RUN` |
| `listReviewFeedback` | `review-fixes RUN` |
| `applyReviewFeedback` | `review-fixes RUN --snapshot DIGEST --comment ID --finding ID --note TEXT --light` |
| `listManualQaReports` | `qa reports RUN` |
| `startManualQa` | `qa RUN` |
| `getRunEnvironment` | `env status RUN` |
| `startRunEnvironment` | `env start RUN` |
| `stopRunEnvironment` | `env stop RUN` |
| `openRunTerminal` | `terminal RUN` |
| `createRunTerminalSession` | `terminal RUN --json` |
| `streamRunTerminal` | `terminal RUN` |
| `launchRunTerminal` | `terminal RUN --open shell` or `terminal RUN --open ide` |
| `dispatchReview` | `review URL` or `review --settings JSON --dry-run` |
| `listReviewHistory` | `review-history --order NAME` |
| `listReviewOrders` | `order list --activity` or `order show NAME` |
| `createReviewOrder` | `order create NAME --file PATH` |
| `editReviewOrder` | `order edit NAME --file PATH` |
| `removeReviewOrder` | `order remove NAME` |
| `setReviewOrderEnabled` | `order enable NAME` or `order disable NAME` |
| `sweepReviewOrder` | `review-sweep NAME --json` |
| `listQaOrders` | `qa-order list --activity` or `qa-order show NAME` |
| `createQaOrder` | `qa-order create NAME --file PATH` |
| `editQaOrder` | `qa-order edit NAME --file PATH` |
| `removeQaOrder` | `qa-order remove NAME` |
| `setQaOrderEnabled` | `qa-order enable NAME` or `qa-order disable NAME` |
| `sweepQaOrder` | `qa-sweep NAME --json` |
| `listQaOrderRuns` | `qa-order runs NAME` |
| `verifyQaOrder` | `qa-order verify NAME --settings JSON` |
| `listOrders` | `order scheduled` |
| `getUsage` | `tokens --from DAY --to DAY` |
| `getUsageReport` | `tokens report [RUN]` |
| `getBudgets` | `budget show` |
| `setBudget` | `budget set run TOKENS` or `budget inherit RUN` |
| `listModelPrices` | `prices list` |
| `listPublishedPrices` | `prices published` |
| `confirmPublishedPrices` | `prices confirm MODEL` |
| `setModelPrice` | `prices set MODEL INPUT OUTPUT CACHE_READ CACHE_WRITE` |
| `getProjectProfile` | `profile show --json` |
| `editProjectProfile` | `profile edit --file PATH --if-sha256 DIGEST` |
| `verifyProjectProfile` | `profile verify --background` |
| `approveProjectProfile` | `profile approve --if-sha256 DIGEST` |
| `discoverProjectProfile` | `profile discover` |
| `listStaleWorktrees` | `worktree list-stale` |
| `cleanStaleWorktrees` | `worktree clean-stale` |
| `backUpDatabase` | `db backup DESTINATION` |
| `resetDerivedHistory` | `db reset` |
| `getHealth` | `health` |
| `getReadiness` | `doctor --json` and `preflight --json` (last result) |
| `runReadinessChecks` | `doctor` and `preflight` |
| `getCityPack` | `upgrade-city --check` |
| `upgradeCity` | `upgrade-city --force` |
| `getServiceContext` | `health` |
| `listRigs` | `rig list` |
| `addRig` | `rig add PATH --name NAME --default-branch BRANCH --worktree-base DIR --forge FORGE --host HOST --repo NAMESPACE/PROJECT --mode MODE --yes` |
| `removeRig` | `rig remove NAME` |
| `getNetwork` | `network status` |
| `setNetwork` | `network local` or `network lan` |
| `createPairing` | `pair` |
| `listDevices` | `devices list` |
| `revokeDevice` | `devices revoke ID` |

The Runs list opens one **New run** dialog for Feature, AI Manual QA and Code
Review. Each flow reviews its settings before dispatch and opens the returned
run. QA lists only closed features with a recorded published revision and
shows that exact revision. One-off Code Review accepts a pasted pull or merge
request URL on its own, as `bulletfarm review URL` and the MCP
`dispatch_review` tool do: the automation that watches the change's repository
reviews it. A change number needs the automation chosen, as with
`review --order NAME NUMBER`. Either way the run uses an existing automation
and never creates or changes one. The dialog opens the returned review run
(`runId`). A change that is being reviewed, or was already reviewed, starts
nothing: the dialog names that run with a link to it and, for a finished
review, offers **Review again…**, which confirms before it sends `force`
(`review --force`, `dispatch_review` with `force`) and, when the change has a new
revision, offers a review of the whole change (`--full`, `full`) instead of one of
what changed since. An active review is never
duplicated. **Review a change…** in a Code Review rule's menu does the same,
and confirms its "Review again" option in a dialog. Going Back preserves the entered settings;
closing the dialog discards them.

Each open run in the Runs list shows its lifecycle stages in a compact strip.
`listRuns` carries them in `stages`, derived from the same recorded facts as
the run detail, so the list and the detail show the same stage states.

The Harvest also shows how the project's CI judged each published draft. The
list itself never asks the forge: the panel reads `listRunChecks` beside it,
which covers the 40 newest published runs with one forge request for up to
twenty changes and is shared by every client for a minute. A harvested run
whose checks fail reads **Checks failing** instead of **Harvested**; a state
that could not be read is **Unknown**, and an older run is **Not read**.

In the run panel, abort, rework, an update from the target branch, gate retries and gate skips require explicit
confirmation; a skip also requires a reason. Retrying the currently eligible
gate attempt destroys nothing, but the check runs again and may re-engage the
step's agent, which spends tokens, so the panel confirms it too. Draft PR/MR links open the recorded HTTP(S)
change, not a repository URL inferred by the panel. The CLI and MCP expose the
same run, iteration and reason fields without browser confirmations.

Moving a city to the installed Bullet Farm (`upgradeCity`, **Health ›
Readiness › Move to installed version…**) runs the installed `bulletfarm`
rather than the city's own verbs, which do not exist when the version the city
names was removed. With a run in flight the CLI and MCP refuse without
`force`; the panel names the runs and what they lose, and confirming sends it.

Accepting a city or worktree base in a temporary directory
(`--allow-temporary`) exists in the CLI only: it is meant for trials, and the
panel and MCP report the refusal with its reason.

Two other HTTP operations support clients. A new device calls
`exchangePairing` when it opens its invitation. The panel subscribes to
`streamEvents` for live updates. The run terminal (`createRunTerminalSession`,
`streamRunTerminal`, `launchRunTerminal`, `openRunTerminal`) and the agent
viewer serve only the local panel on the host: a paired device is refused and
MCP has no terminal tool.

The panel names the attached city and the rig it serves in the navigation
(`getServiceContext`; the CLI prints them with `health`). The control center
serves one rig, chosen when it starts: `-rig NAME` or `BULLETFARM_RIG`, else
the city's only project rig. It cannot switch rigs while it runs; to serve
another, reinstall it with `bulletfarm-cc service install -city CITY -rig
NAME`. Settings › Rigs lists, adds and removes the city's rigs with the same
`rig` verb as the CLI: Add takes the non-interactive `rig add --yes` inputs
(only the path is required), and Remove confirms what it detaches (the
binding and the rig's settings) and what stays on disk (the checkout, its
bead store and worktrees).

Local setup and diagnostics have their own commands: `init`, `profile`,
`doctor`, `preflight` and `completion`.
