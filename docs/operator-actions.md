# Operator actions in the CLI

Each command below follows `bulletfarm`. Use `bulletfarm VERB --help` for
optional flags and `--city DIR` or `--rig NAME` to select a project.

| HTTP operation | CLI command |
|---|---|
| `listAgents` | `agents list` |
| `getAgent` | `agents show SESSION` |
| `stopAgent` | `agents stop SESSION` |
| `openAgentTerminal` | `agents attach SESSION` |
| `dispatchRun` | `dispatch SPEC` |
| `listRuns` | `status` |
| `getRun` | `show RUN` |
| `getRunDesign` | `design RUN` |
| `editRunDesign` | `design RUN --file DESIGN --if-sha256 DIGEST` |
| `approveRunDesign` | `approve RUN` |
| `sendBackRunDesign` | `send-back RUN --note TEXT` |
| `abortRun` | `abort RUN` |
| `retryGate` | `retry-gate RUN ITERATION` |
| `skipGate` | `skip-gate RUN ITERATION --reason TEXT` |
| `reworkRun` | `rework RUN --note TEXT` |
| `listReviewFeedback` | `review-fixes RUN` |
| `applyReviewFeedback` | `review-fixes RUN --snapshot DIGEST --comment ID` |
| `listManualQaReports` | `qa reports RUN` |
| `startManualQa` | `qa RUN` |
| `getRunEnvironment` | `env status RUN` |
| `startRunEnvironment` | `env start RUN` |
| `stopRunEnvironment` | `env stop RUN` |
| `openRunTerminal` | `terminal RUN` |
| `dispatchReview` | `review URL` |
| `listReviewHistory` | `review-history` |
| `listReviewOrders` | `order list` |
| `createReviewOrder` | `order create NAME --file PATH` |
| `editReviewOrder` | `order edit NAME --file PATH` |
| `removeReviewOrder` | `order remove NAME` |
| `setReviewOrderEnabled` | `order enable NAME` or `order disable NAME` |
| `listOrders` | `order scheduled` |
| `getUsage` | `tokens` |
| `getBudgets` | `budget show` |
| `setBudget` | `budget set run TOKENS` or `budget inherit RUN` |
| `listModelPrices` | `prices list` |
| `setModelPrice` | `prices set MODEL INPUT OUTPUT CACHE_READ CACHE_WRITE` |
| `listStaleWorktrees` | `worktree list-stale` |
| `cleanStaleWorktrees` | `worktree clean-stale` |
| `backUpDatabase` | `db backup DESTINATION` |
| `resetDerivedHistory` | `db reset` |
| `getHealth` | `health` |
| `getNetwork` | `network status` |
| `setNetwork` | `network local` or `network lan` |
| `createPairing` | `pair` |
| `listDevices` | `devices list` |
| `revokeDevice` | `devices revoke ID` |

Two other HTTP operations support clients. A new device calls
`exchangePairing` when it opens its invitation. The panel subscribes to
`streamEvents` for live updates. The terminal opens only on the host.

Local setup and diagnostics have their own commands: `init`, `rig`,
`profile`, `doctor`, `preflight` and `completion`.
