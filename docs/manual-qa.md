# Manual QA

Once the pipeline has published its draft, select **Start Manual QA** on
the finished run, call the MCP tool `start_manual_qa`, or run:

```sh
bulletfarm --city CITY --rig RIG qa SOURCE_RUN --json
```

The operation creates a separate QA convoy and a worktree at the feature's
published commit. It starts the confirmed profile's isolated preview with
a fresh port and data directory. The completed feature's convoy can stay
closed. Concurrent requests for the same revision share the active QA
attempt. Another request after completion starts a fresh one.

The QA assignment contains the pinned spec and the criteria from the approved
design or Solo receipt. It also includes scenarios recorded in the Tester's
`manual_qa` handoff. The agent exercises the running product using documented
HTTP interactions on its assigned loopback origin. It can send synthetic JSON
requests and observe persisted data with a second request. Every pass or fail
cites its actual interaction IDs. The trace stores each method, path, response
status and body digest. Response samples are bounded and available to the agent.
A graphical browser or native CLI scenario that requires an unsupported driver
receives an explicit `untested` result and reason.

The final gate checks the source run, QA run, attempt, published head, exact
criterion coverage and observed interaction IDs. It releases the preview,
records the result on the QA convoy and makes it available on the source run.
A failed criterion is an observed product result. A blocked report identifies a
problem that prevented QA from producing results.

Read the results on the source run in the panel, through `list_manual_qa_reports`,
or from the host:

```sh
bulletfarm --city CITY --rig RIG qa reports SOURCE_RUN --json
```

For a report with failed criteria, **Send failed criteria to rework** sends
the source run's rework action the tested revision, failed criteria, actions
and observations. Passing and untested results stay in the QA report. The
same rework action is available through `bulletfarm rework` and `rework_run`.
