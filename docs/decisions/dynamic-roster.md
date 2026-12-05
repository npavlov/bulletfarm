# Decision: how the architect's plan becomes executable work

| | |
|---|---|
| Status | Proposed (spike result) |
| Date | 2026-12-04 |
| Engine | Gas City `gc` **1.5.1** (commit 4f698fe), `bd` 1.3.4, `dolt` 2.3.5 |
| Toy | [`dynamic-roster/`](dynamic-roster/README.md) — `run-demo.sh` reproduces it |

> **Later owner decisions (2026-12-04).** The planning role is called the
> **architect** (this record says Imperator). A spec is a folder, and the
> architect writes a detailed technical design to `design.md` in it instead of
> a plan section in the spec file. The mechanism recorded here is unchanged:
> the work plan in `design.md` becomes unit beads. Each new Full design assigns
> a fixed Backend, Frontend, Fullstack or Security specialist to each unit and
> selects independent feature-local testing where needed. An independent Design
> Reviewer must pass the exact design digest before this dispatch in either mode.

`gc` was upgraded from 1.4.2 to 1.5.1 during the spike. Every result below was
produced or re-run on 1.5.1; the option (a) compile matrix gave identical output
on both versions.

## The question

A `gc` formula is a static graph. The architect (Imperator, strong tier) decides
per spec how many hands are needed — possibly one, possibly "one model does the
whole spec" — and the units may depend on each other. How does that plan become
executable work, with a gate per unit and a run a dashboard can follow?

## Decision

**The plan becomes data, and one fixed formula drains it.** After the plan is
written into the spec (and approved, in manual mode), a dispatch script turns
the plan section into one *unit bead* per hand, with a `bd` `blocks` edge for
each dependency, groups them in one convoy, and slings a fixed build formula
onto that convoy; the formula's `[steps.drain]` instantiates one fixed unit
formula per unit bead — each with its own `[steps.check]` gate — in dependency
order, and ends with an integrate step whose gate fails the run if any unit
failed.

```
spec.md  ## Plan  ```roster            roster-dispatch.sh            roster-build (one workflow)
storage  | ... |              ──►  unit beads + blocks edges  ──►  drain ─┬─ roster-unit(storage) ─┐
handlers | ... | storage           one convoy                             ├─ roster-unit(cli)     ├─► integrate
cli      | ... |                   gc sling … --on roster-build           └─ roster-unit(handlers)┘   [verdict gate]
                                                                              (blocked on storage's root)
```

N is the number of plan lines. N = 1 is the same path ("one model implements
the whole spec" is a one-line plan). The two formulas never change per spec.

This is option (b) and option (c) combined, with the engine's own fan-out
primitive (`drain`, which the formula spec calls "the canonical v2 fan-out")
doing the part neither does well alone:

- from (c): the units are real beads created from the plan, so N and the
  dependency graph are data;
- from (b): planning and building are two stages, which is also where manual
  mode stops for approval;
- from neither: `gc` itself, not our script, creates the per-unit workflows,
  routes them, orders them by the unit beads' dependencies, and runs each
  unit's gate and retries.

Where the dispatch runs is a pipeline detail, not part of this decision: in
manual mode the approve verb runs it after a passing review; in automatic mode
the passing review gate does. A single-workflow variant (plan step and drain in one formula) also works
— see "Variant" below — but relies on rewriting an engine-owned key.

## Evidence

All experiments ran in throwaway cities under `/tmp` created with
`gc init --template minimal --no-start` (never registered with the supervisor),
with the control dispatcher run by hand
(`GC_SESSION_ID=… GC_SESSION_NAME=… gc convoy control --serve --follow core.control-dispatcher`)
and script workers claiming through `gc hook --claim --json`. No model ran.

### (a) Superset formula switched by vars

A formula with a `plan` step, slots `solo`, `hand-1` (with a check),
`hand-2` (needs `hand-1`), `hand-3`, each with `condition = "{{hN}}"`, and
`integrate` needing every slot.

```
gc formula show roster-superset --var h1=0 --var h2=1 --var h3=0 --var solo=0
  ├── roster-superset.plan
  ├── roster-superset.hand-2   [needs: roster-superset.plan]          # edge to hand-1 dropped
  ├── roster-superset.integrate [needs: roster-superset.hand-2]
  └── roster-superset.workflow-finalize [needs: roster-superset.integrate]

gc formula show roster-superset --var h1=0 --var h2=0 --var h3=0 --var solo=0
  ├── roster-superset.plan
  ├── roster-superset.integrate                                       # no needs at all
  └── roster-superset.workflow-finalize [needs: roster-superset.plan, roster-superset.integrate]
```

- A `needs` edge to a filtered-out step is **silently dropped** (documented:
  "excluded steps are removed from the recipe along with their dependency
  edges").
- The consequence is not documented: a step whose only path to `plan` ran
  through filtered steps **loses its ordering entirely**. Slung with all slots
  off, `gc bd ready` immediately listed both `Architect plans` and `Integrate`.
- At runtime (`h1=1 h2=1`) it works: `hand-2` waited for `hand-1`'s gate, the
  workflow closed `pass`.
- The fatal problem is timing: conditions are evaluated when the formula is
  compiled, i.e. at sling time, **before** the plan step has run. The architect
  cannot choose N inside the workflow that needs N. (a) is therefore really a
  second stage of (b), with a hard ceiling on N, and dependencies limited to
  edges pre-wired between slot numbers — conditions apply to steps, not edges.

### (b) Two-stage: plan first, then build from the plan

**b1 — sling the unit formula once per unit** (`gc sling core.control-dispatcher <unit-bead> --on roster-unit`,
two unit beads, the second `blocks`-dependent on the first):
both unit workflows' steps were Ready at once. A targeted workflow does **not**
inherit its source bead's dependencies, so the dispatcher would have to wire
cross-workflow edges after the fact (a race with a claiming worker) or hold the
dependent sling back with a poller. Roots are promoted to `in_progress` by
sling, so they are not claimable. Each unit gets its own root; nothing groups
them unless the dispatcher builds a convoy too.

**b2 — engine-native `on_complete` fan-out over the plan step's output**
(`for_each = "output.units"`, bond formula per item; the plan step closes with
`gc.output_json = {"units":[…]}`):

- the bond must be `type = "expansion"`; a workflow formula is quarantined:
  `"roster-unit-plain" is not an expansion formula (type=workflow)`;
- with an expansion bond, three gated units appeared in the same workflow — but
  all three were Ready at once: there is no per-item dependency, only
  `parallel` or `sequential` for the whole set;
- `integrate` (`needs = ["plan"]`) was Ready immediately, alongside the units:
  the injected `plan-fanout` step cannot be named in `needs`
  (`needs references unknown step "plan-fanout"`).

**b3 — the chosen shape: dispatch → convoy → `drain`.** Measured by
`run-demo.sh` (three runs, all `ok`; output abridged):

```
== run retry: dispatch
convoy=ro-2hv root=ro-g4e units=3
hand: closed … unit=storage
hand: closed … unit=cli
hand: closed … unit=handlers          # attempt 1
hand: closed … unit=handlers          # attempt 2, same hand
architect: closed … [Integrate the units of …/spec-retry.md]
Progress: 3/3 closed
13:06:32 check unit=storage  attempt=1 -> pass
13:06:41 check unit=cli      attempt=1 -> pass
13:07:05 check unit=handlers attempt=1 -> fail
13:07:17 check unit=handlers attempt=2 -> pass
13:07:44 verdict root=ro-g4e units=pass
== run retry: workflow root ro-g4e: closed pass
```

- The drain manifest (`gc.drain_manifest.v1` on the drain bead) lists one row
  per unit bead, in dependency order; the dependent unit's workflow was created
  blocked on its blocker's workflow **root** and became Ready only after that
  unit's gate passed.
- Each unit has its own `[steps.check]` loop: a failed check spawned
  `iteration.2` on the same route, as for any gated step.
- Fail scenario (`storage` fails every attempt): three attempts, drain
  `outcome=fail`, the run closes `fail` through the verdict gate, convoy 1/3.

### (c) Beads created directly with routing metadata

```
bd create "C unit storage" --metadata '{"gc.run_target":"hand"}'
gc hook hand        → not listed;   gc.routed_to absent
gc sling hand <id>  → "Auto-convoy ro-5sd / Slung … → hand"; gc.routed_to=hand
```

- `gc.run_target` on a hand-made bead is inert: only a formula compile + sling
  derives `gc.routed_to`, and `gc` source (`graphroute`) confirms `gc.run_target`
  is a compile-time authoring hint. Writing `gc.routed_to` by hand would work but
  breaks the "author one key, the engine derives the other" rule.
- After `gc sling`, the dependency between the two beads was respected (the
  dependent was not Ready). But a plain bead has **no check gate and no retry**,
  and each sling made its own auto-convoy.

So (c) alone gives variable N and dependencies, but not gates. Its useful half
— the plan as unit beads with `blocks` edges — is exactly the input `drain`
wants.

### Variant: plan and build in one workflow

The upstream `gascity` methodology pack does decomposition and drain in one
workflow: its decompose step creates the unit convoy and rewrites
`gc.input_convoy_id` on the workflow root, and a later drain step reads it.
Reproduced: a formula `plan → drain`, slung onto a one-bead spec; before the
plan step closed, `gc bd update <root> --set-metadata gc.input_convoy_id=<new convoy>`;
the drain expanded the **new** convoy's members. It works on 1.5.1, but the
contract is only stated in that pack's prompt prose, not in the formula spec;
two-stage keeps the drain's input fixed at sling time and gives manual mode its
natural stopping point.

## Comparison

| | (a) superset | (b1) sling per unit | (b2) `on_complete` | (c) direct beads | **chosen: convoy + drain** |
|---|---|---|---|---|---|
| Variable N | No: fixed ceiling, chosen before the plan exists | Yes | Yes | Yes | Yes |
| Unit dependencies | Only pre-wired slot edges; a dropped edge can un-order a step | Not inherited; script must wire edges (race) | None (all parallel or all sequential) | Yes (`blocks`) | Yes: engine projects `blocks` onto item roots |
| Gate + retries per unit | Yes | Yes | Yes | **No** | Yes |
| Downstream waits for all units | Yes (unless filtered) | Script's job | **No** — integrate ran beside units | Script's job | Yes (`needs = ["units"]`) |
| Dashboard | One root; slot names, not unit names | N unrelated roots | One root | N auto-convoys | One plan convoy (`gc convoy status`: unit titles, closed count) + one root + manifest |
| Undocumented behaviour relied on | Dropped-edge consequence | Cross-workflow edge timing | Fan-out naming | Hand-set routing, or none | Roots claimable (#6461) workaround; see risks |

## Rejected

- **(a) Superset formula.** The decision it encodes is taken before the plan
  exists; N has a ceiling; dependencies cannot follow the plan; and a silently
  dropped edge can start the integrate step before planning (measured above).
- **(b1) One sling per unit.** Gives gates, but the engine ignores the unit
  beads' dependencies, so ordering becomes our own scheduler — the orchestrator
  we decided not to write.
- **(b2) `on_complete`.** Right shape on paper (fan-out from the plan's
  output), but no dependencies between units and nothing downstream can wait
  for the fan-out.
- **(c) Direct beads alone.** No gate, no retry: units would close on the
  hand's word.

## Open risks

1. **Drain item roots are claimable** — upstream
   [gastownhall/gascity#6461](https://github.com/gastownhall/gascity/issues/6461),
   open; reproduced on 1.5.1. Each unit's workflow root is created `open`,
   unassigned and routed to the drain step's `gc.run_target`.
   - Routed to `core.control-dispatcher`, the dispatcher quarantined every
     root (`unsupported control bead kind "workflow"`), the roots closed
     early, every unit's check was skipped (`control closed: workflow root
     already settled`) and the drain failed.
   - Routed to `hand` (what the upstream pack does), the hand claimed and
     closed a root while that unit's retry was pending: the retry was skipped,
     the dependent unit started before its blocker's gate passed, and the drain
     reported `pass`. **A gate was silently bypassed.**
   - Workaround in the toy: route the drain to `unit-root`, an agent that is
     never started (`suspended = true`, `scale_check = "echo 0"`). Verified with
     script workers only. **Not verified under a live supervisor**: that it
     never spawns a `unit-root` session for the routed roots, or that a suspended
     agent in an imported pack is honoured (the owner's earlier project found
     `gc agent suspend` does not apply to pack agents). Drop the workaround when
     #6461 is fixed.
2. **A failed unit does not stop its dependents.** A failed unit's root closes,
   and a closed blocker unblocks whatever its outcome: `handlers` was handed to
   a hand after `storage` exhausted its attempts (the demo asserts this). The
   drain does record it (`item_outcome_fail` on both rows), but the tokens are
   spent. Needs a guard — e.g. the hand's first action, or a pre-claim check,
   refuses a unit whose blocking unit did not pass. `on_item_failure =
   "skip_remaining"` only applies to shared drains.
3. **A failed drain does not fail the run by itself.** `integrate` still ran
   and, without the toy's `units-verdict.sh` gate, the workflow closed `pass`:
   `workflow-finalize` aggregates only the graph's sinks. Keep a verdict gate on
   the last step.
4. **Check paths must be inside the city.** An absolute `path = "/bin/true"`
   was quarantined: `absolute gc.check_path "/bin/true" escapes trusted roots`.
   The toy passes `city_dir` as a var and uses `{{city_dir}}/assets/…`; vars
   given to the build formula reached the drained unit formula.
5. **Per-unit routing is uniform.** The drain runs one formula for every unit;
   it cannot take a different tier or role per unit from the unit bead. Fine
   for the original one-role spike. In the Full pipeline the dispatcher groups
   units by implementation role and whether they need a Tester. Each group
   supplies its own native drain target, and one Integrator joins the results.
6. **Unit status for the dashboard.** The drain never closes the member beads.
   The toy's unit gate closes the unit bead on pass, so `gc convoy status`
   counts finished units; a dependent unit's bead cannot be closed while its
   blocker is open (bd refuses), which happens to be the right answer.
7. **Harness, not engine.** One demo run of six stalled with no work dispatched
   and once a gate ran ~10 minutes after its step closed; both are consistent
   with the hand-run dispatcher loop backing off without the supervisor's
   pokes. Not investigated further; repeat under a real supervisor before
   relying on latency.

## Behaviour relied on but not verified

- That a real agent session (Claude Code or Codex under the supervisor) claims
  exactly as `gc hook --claim` did for the script workers.
- The `unit-root` parking agent under a live supervisor (risk 1).
- Drain behaviour above `max_units = 20` and with more than one dependency
  level (only one `needs` edge was exercised; the drain design doc says rows
  are materialized in dependency order generally).
- The single-workflow variant beyond one run.
