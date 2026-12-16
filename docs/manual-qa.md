# Manual QA

Once the pipeline has published its draft, select **Start Manual QA** on
the finished run or choose **Runs → New run → AI Manual QA**. The dialog
lists only closed features with a published revision and confirms the exact
revision before starting. You can also call the MCP tool `start_manual_qa`,
or run:

```sh
bulletfarm --city CITY --rig RIG qa SOURCE_RUN --json
```

The operation creates a separate QA convoy and a worktree at the feature's
published commit. It starts the confirmed profile's isolated preview with
a fresh port and data directory. The completed feature's convoy can stay
closed. Concurrent requests for the same revision share the active QA
attempt. Another request after completion starts a fresh one.

Before it records anything, the operation checks the published revision in a
disposable checkout: its spec folder, that its design is the accepted one, its
acceptance criteria and Tester handoffs, and that its profile is confirmed
and configures a preview. A start refused there records no QA run and leaves
no worktree. A build that needs longer than 50 seconds to start goes on
starting while the plan is written; the plan's gate waits for it, and ends the
QA run with the reason when the build does not start. If a later step fails
before that, for example the preview's start command fails at once,
the QA checkout is removed and the QA run stays open with the reason; the
error names it, as a failed dispatch does. Start QA again to retry it (the
request reuses it), or abort it with `bulletfarm abort QA_RUN`, `abort_run` or
the panel's **Abort run**. QA builds the feature with the profile the feature
ran with; see [Runs keep the profile they started with](profile.md#runs-keep-the-profile-they-started-with).

A separately configured QA automation can start the same flow when an observed
draft PR/MR becomes ready for review. See [Orders and automations](orders.md).

## Plan before execution

The QA formula has two stages. The **QA planner** reads the pinned spec,
approved criteria and Tester handoff but does not exercise the product. It
writes one scenario for every assigned criterion, with:

- a stable scenario ID and the criterion's exact original text;
- the required driver, either `browser` or `http`;
- one concrete action and its expected user-visible observation.

For HTTP, the action is exactly `METHOD /path`, including a synthetic query
string when required. For a browser, it is the exact concise action the
executor will perform. The planner does not assume a web frontend or invent
framework-specific commands; the specification and project documentation must
support the selected interaction.

The planning gate checks the source run, QA run, iteration, attempt, pinned
head and exact criterion coverage. It writes the validated `plan.json` and its
SHA-256 digest into the QA receipt metadata. The executor reads this unchanged
plan. A missing, edited or stale plan stops the report gate rather than
allowing execution to redefine the criteria.

## Execute and record evidence

Every interaction is bound to its planned scenario, claimed iteration bead,
numeric execution attempt and exact planned action. An interaction supplies
evidence only for that scenario. Do not cite it for another scenario or reuse
an ambiguous interaction ID.

### HTTP scenarios

Use the HTTP driver on the assigned loopback preview:

```sh
ruby PACK/commands/qa/drive.rb CITY RIG QA_RUN SCENARIO_ID BEAD_ID ATTEMPT GET /path
```

For a documented state change, use POST, PUT or PATCH and pass a synthetic JSON
body on standard input after `--json-body`. The driver refuses a request made
before planning, a different method or path, a non-loopback origin and any
target outside the assigned preview. It returns a bounded response sample and
an interaction ID. The retained trace contains the scenario, bead, attempt,
method, path, response status and response-body digest; query parameters and
response samples are not retained in the trace.

### Browser scenarios with Playwright MCP

Only the Manual QA role has a browser: the `browser` option in the city's
`providers.toml` starts a pinned Playwright MCP server with `npx`, so the host
needs Node.js 20 or newer and Google Chrome. The browser runs headless with a
profile that is gone after the session. Your own Playwright configuration is
not used. With Codex, Manual QA has no browser yet.

Browser scenarios require actual Playwright MCP browser tools against the
assigned preview URL. Navigate only to that loopback origin, inspect browser
snapshots, perform the planned action and capture a screenshot when it adds
useful evidence. HTTP requests, source inspection, a simulated DOM and an
agent's description of an action are not substitutes for browser execution.

After each actual Playwright observation, record it with:

```sh
ruby PACK/commands/qa/browser.rb CITY RIG QA_RUN SCENARIO_ID BEAD_ID ATTEMPT \
  "EXACT PLANNED ACTION" "OBSERVED RESULT" [SCREENSHOT]
```

The recorder refuses an unplanned scenario or changed action and returns an
interaction ID bound to the current preview. Its written observation is
explicitly marked `agent-attestation`: it is what the agent reports observing,
not an independently generated browser trace. A supplied screenshot must be an
artifact captured by Playwright MCP. It is preserved separately and marked
`playwright-mcp-artifact`; adding one does not change the observation's source.

Screenshots must be regular, non-symlink PNG or JPEG files no larger than
8 MiB. The recorder copies them into the QA run's private `evidence/`
directory, stores a relative path and records the copied file's SHA-256 digest.
The report gate checks that the path stays inside that directory and that the
artifact still matches its digest.

If Playwright MCP is unavailable, the browser cannot navigate, or a scenario
requires another unsupported driver such as a native CLI, mark that scenario
`untested` with the exact reason. Do not manufacture an observation or claim a
Playwright run that did not occur.

## Report and retain results

For every planned scenario, report its ID, exact criterion, action and outcome.
Every `pass` or `fail` cites the interaction IDs that substantiate it. A failed
criterion is an observed product result, not an infrastructure failure. Use
`blocked` when a missing spec, wrong head, failed preview or another problem
prevents QA from producing results.

The final gate checks the source run, QA run, attempt, published head, exact
criterion coverage, unchanged plan and observed interaction IDs. It releases
the preview, records the result on the QA convoy and makes it available on the
source feature's run history. A plan that is blocked, invalid or could not be
checked ends the run in the same way, and the exercise step never starts. The panel shows both the plan and the resulting
evidence; the CLI and MCP expose the same report.

Read the results on the source run in the panel, through
`list_manual_qa_reports`, or from the host:

```sh
bulletfarm --city CITY --rig RIG qa reports SOURCE_RUN --json
```

For a report with failed criteria, **Send failed criteria to rework** sends
the source run's rework action the tested revision, failed criteria, actions
and observations. Passing and untested results stay in the QA report. The
same rework action is available through `bulletfarm rework` and `rework_run`.
