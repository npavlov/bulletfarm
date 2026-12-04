# Dynamic roster: the toy

The smallest working version of the decision in
[`../dynamic-roster.md`](../dynamic-roster.md): the architect's plan, written
into the spec file, becomes one convoy of unit beads, and one `gc` workflow
drains that convoy into one gated workflow per unit.

No model runs. Script workers (`scripts/toy-worker.sh`) stand in for agent
sessions and use the real claim protocol (`gc hook --claim`).

## Reproduce

```bash
bash docs/decisions/dynamic-roster/run-demo.sh            # city in /tmp/bf-roster-demo
bash docs/decisions/dynamic-roster/run-demo.sh /tmp/other # or another /tmp path
```

Needs `gc` 1.5.1, `bd`, `dolt` and `python3`. It takes about three minutes,
prints every claim, every gate verdict and the convoy as a dashboard sees it,
and ends with `ok`/`FAIL` lines; the exit code is non-zero on any `FAIL`.

The city is created with `gc init --no-start`, so it is never registered with
the machine supervisor. The demo runs the control dispatcher loop itself
(`gc convoy control --serve`, with a fake session identity) and on exit stops
that loop and the city's own dolt server.

## Files

| File | Role |
|---|---|
| `example-spec.md` | A spec whose plan section holds a ```` ```roster ```` block: one line per unit, `id \| title \| needs`. |
| `scripts/roster-dispatch.sh` | Validates the plan, creates one unit bead per line, a `blocks` edge per `needs`, one convoy over all units, and slings `roster-build` onto the convoy. |
| `formulas/roster-build.toml` | `drain` over the convoy (one `roster-unit` per unit, dependency-ordered), then `integrate` with the run's verdict gate. |
| `formulas/roster-unit.toml` | One unit: one hand step with its own `[steps.check]` (3 attempts). |
| `scripts/unit-check.sh` | Toy unit gate. Finds its unit through the bead graph; on pass closes the unit bead so the convoy counts progress. |
| `scripts/units-verdict.sh` | Gate on `integrate`: fails the run if the drain failed. |
| `scripts/toy-worker.sh` | Stand-in for an agent session; refuses (and reports) a workflow root. |
| `agents/` | `architect`, `hand`, and `unit-root` — a parking target that is never started, so no worker can claim a unit's workflow root (gastownhall/gascity#6461). |

## What the demo runs

1. **retry**: three units, `handlers` needs `storage`; `handlers`' gate fails
   once. Expected: `storage` and `cli` run in parallel, `handlers` starts only
   after `storage` passed, retries once on the same hand, the run passes, the
   convoy shows 3/3.
2. **fail**: `storage` fails every attempt. Expected: three attempts, then the
   run closes `fail` through the verdict gate; the convoy shows 1/3. It also
   asserts the known gap: `handlers` is still handed to a hand after its
   blocker failed.
