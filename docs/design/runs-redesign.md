# Runs area redesign proposal

Scope: the runs list, everything inside an opened run, and moving between them.
Companion: `design-shell.md` (Automations, Agents, Guzzoline, Health, Settings, global
navigation, design-system audit). Shared rules applied throughout: tabs split a page into
views; actions are `Button`s in the `PageHeader` action area or a `Panel` action slot;
links only move to another resource and look like navigation; growing lists are
`DataTable`s with filters; anything that advances, spends or destroys confirms in a
`Dialog`/`ConfirmDialog`; results are `Toast`s; tokens only; Night and Day.

Evidence: current screens at HEAD, `api/openapi.yaml`, the live panel (one feature run
`expens-cnu` in Planning, plus one internal convoy that leaks into the list), and the earlier
control center (ideas only).

---

## 0. What is wrong today, in one paragraph

The list is a stack of `RunCard`s with a stat strip that adds nothing ("Tracked units 1").
`RunCard` prints "Current step / Waiting for / Can advance" for any `nextAction` object, and the
API returns that object with empty strings for completed-feature listings, so the owner sees
empty rows. The live list also shows an internal convoy ("input convoy for expens-cnu-plan-1",
`owned:false`, kind `legacy`) as if it were a run, and "Can advance" leaks a raw bead id
("hq-wisp-3i0a; Gas City confirms the transition"). Inside a run, the header has no actions,
the back control is an inline "All runs" link next to a raw id, the Progress tab is one long
panel (facts, units, every gate attempt with its own log), and Rework, Review comments, Manual
QA and Abort are stacked under it as more panels. Approve, send back, address comments,
start QA, QA rework, gate retry and stop preview run without a confirmation. Results show as
inline banners in different places.

---

## 1. Runs list at scale

### Layout decision

One `DataTable` (compact density), not cards. Above it, primary `Tabs` with counts split the
list by who must act, and a filter bar narrows it. The page reads only the list endpoint; no
per-row detail fetches.

```
Tabs:  Needs you (3)  ·  Active (37)  ·  Harvest (412)
```

- **Needs you**: runs whose next step belongs to the operator: answers, design approval,
  a pending gate decision, a blocked unit or a blocked QA run. This is the default tab when
  it is non-empty; otherwise the list opens on Active. A rail `Count` on the "Runs" nav item
  shows the same number (shell designer owns the nav badge).
- **Active**: every open run, needs-you rows first, then by last update.
- **Harvest**: finished runs (harvested, aborted, failed), newest first, server-paginated.

No "All" tab: search plus the Harvest tab covers it, and "All" mixes 40 live rows with
hundreds of finished ones.

### Columns (in order)

| Column | Content | Narrow (< 40rem) |
|---|---|---|
| State | `Pill` with a phase word: Awaiting answers, Awaiting approval, Gate decision, Blocked (bad); Planning, Design review, Implementing, Testing, Integrating (wait); Harvested (ok); Aborted, Failed (bad); Queued (idle) | shown |
| Run | Title as a row link (the run's spec name without the redundant "Feature:" prefix). Line 2 in muted text: type icon and name (Feature · Full / Feature · Direct / AI Manual QA / Code Review), `Mono` id, source (spec path, source feature, or `repo!123`) | shown |
| Stage | Compact `Stepper`: one cell per lifecycle stage plus the current stage label ("Implement 3/5") | hidden |
| Waiting for | Short owner phrase: "You: 3 questions", "You: approve design", "You: gate test, attempt 2", "Architect", "Hands (2 of 5)", "Integrate gate". Never a bead id. | hidden |
| Tokens | Data face, right-aligned, "1.2 M"; "—" when not measured | hidden |
| Updated | "4 min ago" with the absolute time in a `Tooltip` and `<time>` | shown |
| Action | One contextual `Button` (size sm) plus a `Menu` | shown |

The **Action** column holds one contextual button:

| Run state | Button | What it does |
|---|---|---|
| Awaiting answers | **Answer (3)** primary | Opens the Answer-questions dialog in place (safe: the dialog shows every question, and submitting it is the confirmation) |
| Awaiting approval | **Review design** | Opens the run on Design & approval. No approve from the list: approval needs the design read and its digest pinned. |
| Gate decision | **Resolve gate** | Opens the run on Verification, where the gate is retried or skipped |
| Blocked | **Inspect** | Opens the run on its blocking tab (Verification for a feature) |
| Harvested with draft | **Open draft** (external, `Button` with `href`) | Goes to the PR/MR on the forge |
| Anything else | **Open** | Opens the run on Progress |

The row `Menu` ("Actions for <title>") holds Open, Copy run id, Start AI Manual QA
(harvested features; confirm), and Abort run (danger, open runs only; `ConfirmDialog`). The
whole row is a hover target; the title link is the keyboard target, and Enter on it opens the run.

### Sort, filters, persistence

- Default sort on Active: attention rank (blocked, waiting on the operator, gate pending,
  active, queued), then `updatedAt` descending. Sortable columns: Updated, Tokens, State
  (by rank). Harvest default: finished time descending.
- Filter bar: search (title, id, source; `TextField type="search"`), Type `Select` (All, Feature,
  AI Manual QA, Code Review), Flow `SegmentedControl` (Any, Full, Direct; shown only when Type is
  Feature), State `Select` (values for the current tab), and a "Show unmanaged convoys" `Checkbox`,
  off by default, which reveals `owned:false` and legacy convoys. On the right: "12 of 37 runs" and
  a **Clear filters** button when any filter is set.
- Tab, filters and sort live in the hash query (`#/runs?tab=active&type=feature&q=claim`) and
  are remembered in `runPreferences.ts`. Back from a run returns to the same view.

### Volume

Active stays bounded (concurrency), about 40 to 60 rows, so it is rendered in full with no
virtualisation. Harvest is paginated on the server, 50 per page, with "1–50 of 412" and
Previous/Next in the table footer. Search on Harvest is sent to the server.

### States

- **Loading**: `Skeleton variant="table" rows={8}` inside the table area. Tabs show no counts yet.
- **Error with data**: keep the table; the page-header freshness marker reads "Stale · last
  read 12:41" (shared `FreshnessIndicator` from the shell proposal); a `Banner tone="bad"` with
  **Retry** sits above the filter bar.
- **Error without data**: `EmptyState` "Runs could not be read" with **Retry**.
- **Empty per tab**: Needs you: "Nothing needs you. Runs that wait for answers, approval or a gate
  decision appear here." Active: "No runs in progress" with **New run**. Harvest: "Finished runs
  appear here with their draft and results."
- **Filtered empty**: "No runs match these filters" with **Clear filters**.

The stat strip (`RunView.tsx:110-114`) and the "Current runs" Refresh button go. Freshness and
live updates replace manual refresh.

---

## 2. Run detail

### Header

```
[< Runs]  Runs / Feature / claim-status-filter
claim-status-filter                        [Pill: Awaiting approval]
Feature · Full · Manual approval · expens-cnu · specs/claim-status-filter · target main @ f0d67ba
                                  [Review design]  [Rework…]  [⋯ Menu]
```

- **Back**: a `Button tone="ghost"` with a left-chevron icon labelled "Runs". It returns to the
  list with its remembered tab and filters (history back when the list was the previous entry,
  otherwise `#/runs?…` from preferences). A breadcrumb beside it ("Runs / Feature / title")
  is a navigation trail, not body text.
- **Title** in the text face at heading size, because run titles exceed the 20-character display
  limit. **State pill** after it. A **meta line** below in muted text: type, flow, approval
  mode, `Mono` id with copy, source, target branch and pinned commit (AGENTS.md: dispatch pins
  the starting commit).
- **Actions**: at most one primary, chosen by state, then secondary buttons, then a `Menu`.

| State | Primary | Secondary | Menu |
|---|---|---|---|
| Awaiting answers | Answer questions | — | Copy id, Abort run |
| Awaiting approval | Review design (switches tab); on the Design tab the panel holds Approve | — | Copy id, Abort run |
| Gate decision | Resolve gate (switches to Verification) | — | Copy id, Abort run |
| Blocked | Inspect (switches to the blocking tab); the Next line offers Resume…, Resolve gate or Abort run…, whichever continues the run now. Rework reopens only a finished, published feature, so it is not offered on an open run. | — | Copy id, Abort run |
| Running | — | — | Copy id, Open agent session, Abort run |
| Harvested, draft open | Open draft ↗ | Start AI Manual QA…, Rework… | Copy id, Open terminal (local only) |
| QA run done with failures | Send failures to rework… | Open source feature | Copy id |
| Code Review done | Open change ↗ | — | Copy id, Review again… |

Every "…" label opens a `Dialog`. Abort is always a danger `ConfirmDialog` that names the run and
says what is kept.

### "What happens next" strip

The strip sits directly under the header on every tab. It is a titled `Panel` (or a `Banner`
variant, see §4) built from `nextAction`, stated as a sentence and never as raw enum text:

```
NEXT  The Architect is writing the design (Plan, generation 1).
      Waiting for: the plan receipt and its verification · Advances: automatically
      Last confirmed: Planning, 12:45 (4 min ago)              [View agent session]
```

When the operator owns the step, the strip takes the `wait` tone and repeats the primary action.
"View agent session" goes to the Agents session, which is read-only tmux (navigation, so it is a
link styled as navigation).

### Lifecycle stepper (recommended)

The stepper sits on the Progress tab, and a compact version appears in the list. Stages come from the
server (`RunDetail.stages`) so the CLI `show` and MCP `get_run` can print the same thing.

| Track | Stages |
|---|---|
| Feature, full | Questions* → Plan → Design review → Approval† → Implement (n/m) → Test → Integrate → Draft |
| Feature, direct | Questions* → Implement → Test‡ → Integrate → Draft |
| AI Manual QA | Prepare → Test → Report |
| Code Review | Prepare → Review lanes → Verify findings → Publish (or "Report only") |

\* only when questions were asked. † "Automatic" (skipped with a word) in automatic mode.
‡ "Skipped: no Tester" when disabled. Cell states: done, current, needs-you, blocked, failed,
skipped, pending. Each has a word or icon as well as its colour. Clicking a stage opens the tab
that explains it (Approval goes to Design, Integrate to Verification).

### Tabs

Routes: `#/runs/<id>/<tab>`. Each tab fetches its own data when opened. The tab set is decided
from `run.kind`, `flow`, `phase` and `proposalUrl`. While the kind is unknown, only Progress shows, and
the full set appears without later reordering. Unavailable tabs are hidden, never shown with
an "unavailable" EmptyState. Old bookmarks `design`, `changes`, `environment` and `progress` still resolve.

| Tab | Feature full | Feature direct | AI Manual QA | Code Review | Contents |
|---|---|---|---|---|---|
| Progress | ✓ | ✓ | ✓ | ✓ | Stepper; Units `DataTable` (unit, specialist, tester, state pill, latest gate result, attempts); run facts `KeyValue` (flow, mode, target, base commit, started, draft link); for QA the source feature link; for review the target and revision |
| Questions (count while waiting) | if asked | if asked | — | — | Asker, summary of what was checked, each question with why, default and answer; **Answer questions** in the panel action slot; answered-by and time; `questions.md` path |
| Design & approval | ✓ | — | — | — | See wireframe 3: decision panel first, document after |
| Verification | ✓ | ✓ | ✓ | — | A "Final verification" panel first once the final gate ran its checks (each command, what it verifies, result pill, why one was skipped; each acceptance criterion with a result pill and what verified it or why not; and what else was left to Manual QA), then gates grouped by unit, then "Run verification". Attempts in a `DataTable` (gate, attempt, result pill, infra retries, operator note). Selecting an attempt shows its `LogView`. A pending gate's panel action slot has **Retry gate…** (confirm: re-runs the profile command and may re-engage the agent) and **Skip gate…** (danger, reason required, "no draft will be published") |
| Changed files (count) | ✓ | ✓ | ✓ (tested revision) | — | Master–detail: file `DataTable` (status pill toned added/modified/deleted/renamed, path, binary) with a path filter; the selected `Diff` beside it on wide screens, below on narrow. Base commit and worktree in a `KeyValue` footer |
| Results | — | — | ✓ | — | QA test plan and criteria with evidence; failed rows first; blocked reason as a `Banner` |
| Findings (count) | — | — | — | ✓ | Verified findings `DataTable` (location, severity, confidence, finding); selecting one shows evidence and the suggested fix; lanes; verdict and publication |
| Tokens | ✓ | ✓ | ✓ | ✓ | `Stat`s for total tokens, cost and unpriced observations; the run budget `Meter`; tables by role → model and by unit from `/usage/report?run=` and `/usage?group=unit&run=`; handoff wait; a link to Guzzoline filtered to this run |
| Local build | ✓ | ✓ | — | — | State pill, **Start local build**, **Stop local build…** (confirm: stops the preview and removes its isolated data), **Open local build ↗** (local only), host URL for remote viewers, recent output `LogView` |
| QA | after draft | after draft | — | — | QA reports `DataTable` (QA run link, state, tested revision, pass/fail counts, automation); selected report summary; **Start AI Manual QA…** in the panel slot (confirm, cost note); **Send failed criteria to rework…** (confirm, shows the generated note) |
| Draft & feedback | after draft | after draft | — | — | Draft link, revision, review comments loaded on open (not behind "Read review comments") as a checklist; **Address selected comments…** (confirm, lists them) |
| Terminal | local only | local only | — | — | Worktree path `Mono`; **Open terminal in worktree**; result as a Toast. Not rendered at all for remote viewers (AGENTS.md: never served to another device) |

Rework is a header action (Dialog: feedback text plus, for full flow, a checklist of units read
from `units` instead of a free-text `TagInput` of unit ids). Rework does not get its own tab.

---

## 3. Wireframes

### 3.1 Runs list (Active tab, 37 rows)

```
┌ RUNS ─────────────────────────────────────── ● Live · 3 s ago   [+ New run] ┐
│ Needs you (3) │ Active (37) │ Harvest (412)                                 │
│ ────────────────────────────────────────────────────────────────────────── │
│ [⌕ Search title, id, source      ] [Type: All ▾] [State: Any ▾]             │
│ [ ] Show unmanaged convoys                    37 runs        (Clear filters) │
├───────────────────┬──────────────────────────────┬──────────────┬──────────────┬───────┬────────┬──────────────────┤
│ STATE             │ RUN                          │ STAGE        │ WAITING FOR  │ TOKENS│ UPDATED│                  │
├───────────────────┼──────────────────────────────┼──────────────┼──────────────┼───────┼────────┼──────────────────┤
│ [! Awaiting ans.] │ claim-status-filter          │ ◆□□□□□□ Ques │ You: 3 quest.│  41 k │ 2 min  │ [Answer (3)] [⋯] │
│                   │ Feature·Full  expens-cnu  specs/claim-status-filter                                         │
│ [! Awaiting appr.]│ invoice-export-csv           │ ■■■◆□□□ Appr │ You: approve │ 310 k │ 6 min  │ [Review design][⋯]│
│                   │ Feature·Full  expens-a91  specs/invoice-export-csv                                          │
│ [x Gate decision] │ team-calendar-sync           │ ■■■■◆□□ Test │ You: gate    │ 1.2 M │ 11 min │ [Inspect]    [⋯] │
│                   │ Feature·Direct expens-k02 specs/team-calendar-sync  test, attempt 2                         │
│ [~ Implementing]  │ receipt-ocr-retry            │ ■■■■◆□□ 3/5  │ Hands (2)    │ 880 k │ 1 min  │ [Open]       [⋯] │
│ [~ Design review] │ audit-log-retention          │ ■◆□□□□□ Rev. │ Reviewer     │  95 k │ 3 min  │ [Open]       [⋯] │
│ [~ Testing]       │ QA of team-calendar-sync     │ ■◆□ Test     │ QA agent     │ 140 k │ 4 min  │ [Open]       [⋯] │
│                   │ AI Manual QA  expens-q17  from expens-k02                                                   │
│ [~ Review lanes]  │ demo-shop!482                │ ■◆□□ Lanes   │ Reviewers    │  60 k │ 5 min  │ [Open]       [⋯] │
│                   │ Code Review  expens-r88  order: demo-shop                                                   │
│ …  30 more rows, same shape, 2 text lines each (~56 px), page scrolls; header row is sticky              │
└────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
 Narrow (<40rem): STATE · RUN · UPDATED · action. STAGE, WAITING FOR, TOKENS hidden; RUN line 2 keeps "Waiting for".
```

### 3.2 Run detail, Progress tab

```
[< Runs]  Runs / Feature / team-calendar-sync                         ● Live · 2 s ago
TEAM-CALENDAR-SYNC                                        [x Gate decision]
Feature · Direct · Tester on · expens-k02 ⧉ · specs/team-calendar-sync · main @ 7c1e2aa
                                              [Resolve gate]  [⋯]
┌ NEXT ─────────────────────────────────────────────────────────────────────┐
│ ! The "test" gate failed twice for unit "sync-api" and is waiting for you. │
│   Advances when: you retry or skip the gate · Last confirmed: 10:02 (11 m) │
│                                                         [Resolve gate]    │
└───────────────────────────────────────────────────────────────────────────┘
 Progress │ Questions │ Verification (1) │ Changed files (14) │ Tokens │ Local build │ Terminal
 ─────────┴───────────────────────────────────────────────────────────────────────────────
┌ LIFECYCLE ────────────────────────────────────────────────────────────────┐
│ [✓ Questions]──[✓ Implement 2/2]──[! Test]──[ · Integrate]──[ · Draft]     │
│  answered 09:12   done 09:58        gate decision                          │
└───────────────────────────────────────────────────────────────────────────┘
┌ UNITS ────────────────────────────────────────────────────────────────────┐
│ UNIT          SPECIALIST  TESTER    STATE           LAST GATE      ATTEMPTS│
│ sync-api      Solo        Assigned  [x Gate failed] test · fail          2 │
│ sync-ui       Solo        Assigned  [✓ Done]        test · pass          1 │
└───────────────────────────────────────────────────────────────────────────┘
┌ DETAILS ──────────────────────────────────────────────────────────────────┐
│ Flow  Direct (Solo, Tester on)     Started  09:05 (1 h ago)                │
│ Target main @ 7c1e2aa              Tokens   1,204,331  → Tokens tab        │
│ Spec  specs/team-calendar-sync     Draft    not yet published             │
└───────────────────────────────────────────────────────────────────────────┘
```

### 3.3 Run detail, Design & approval tab (awaiting approval)

```
[< Runs]  Runs / Feature / invoice-export-csv
INVOICE-EXPORT-CSV                                       [! Awaiting approval]
Feature · Full · Manual approval · expens-a91 ⧉ · specs/invoice-export-csv
                                                         [Rework…] [⋯]
┌ NEXT ── You approve the reviewed design or send it back to the Architect. ┐
 Progress │ Design & approval │ Changed files (1) │ Tokens │ Local build │ Terminal
┌ DECISION ─────────────────────────── [Send back…] [Edit…] [Approve design] ┐
│ Independent review   Pass · covers this revision (sha 3f9a…)               │
│ Plan checker         5 units, 2 specialists, budget 2.0 M tokens           │
│ Crew                 Architect + 3 hands (Backend ×2, Frontend ×1)         │
│ Generation           2 (sent back once: "split the export endpoint")      │
│ Approving starts implementation and spends tokens on the hands.            │
└───────────────────────────────────────────────────────────────────────────┘
┌ PLAN ─────────────────────────────────────────────────────────────────────┐
│ PlanView: units in order, specialist, tester, writable paths, deps,        │
│ acceptance and security criteria, "not needed and why", budget             │
└───────────────────────────────────────────────────────────────────────────┘
┌ DESIGN DOCUMENT ─────────────────────────────── design.md · [Copy path] ───┐
│ Markdown (headingOffset 2) …                                               │
└───────────────────────────────────────────────────────────────────────────┘

Approve design  → ConfirmDialog "Approve the design for invoice-export-csv?"
                  "3 hands start on 5 units now. Budget 2.0 M tokens." [Cancel] [Approve and start]
Send back…      → Dialog "Send back to Architect": note (optional, multiline), consequence line,
                  [Cancel] [Send back]
Edit…           → Dialog size lg: multiline editor in the data face, digest-checked save,
                  [Discard] [Save design]; a conflict shows a Banner with Reload
While planning or in design review: the DECISION panel shows "The Architect is writing the design" with a Loader; no buttons.
Automatic mode: DECISION shows "Approved automatically after review" with the time.
```

### 3.4 Answer-questions dialog

```
┌ ANSWER QUESTIONS ──────────────────────────────────────────────── [x] ┐
│ The Architect asked 3 questions whose answers change the design.     │
│ Each one has a proposed default. The run continues when you submit.  │
│                                                                      │
│ Q1  Should rejected claims be filterable together with pending?      │
│     Why it matters: decides whether status accepts a list.           │
│     ( ) Use the default: "Single status only"                        │
│     (•) Answer:                                                      │
│     ┌──────────────────────────────────────────────────────────────┐ │
│     │ Allow a comma-separated list.                                │ │
│     └──────────────────────────────────────────────────────────────┘ │
│ ──────────────────────────────────────────────────────────────────── │
│ Q2  Keep the 100-item limit when a filter is set?                    │
│     Why it matters: …                                                │
│     (•) Use the default: "Yes, keep it"   ( ) Answer                 │
│ ──────────────────────────────────────────────────────────────────── │
│ Q3  …                                                                │
│                                                                      │
│ Answers are binding on the design and are committed in questions.md. │
│ 1 written answer · 2 defaults                                        │
│                          [Cancel]  [Accept all defaults]  [Submit]   │
└──────────────────────────────────────────────────────────────────────┘
```

Each question starts on "Use the default". Choosing "Answer" reveals the field; an empty answer
is an error on that field, not a silent default. This replaces the "leave empty to use the default"
checkbox. The live footer summary states what will be sent. Submitting the dialog is the
confirmation (it advances the run), and the result is a Toast: "Answers sent. The Architect continues."
The same dialog opens from the list row, the header and the Questions tab.

---

## 4. Design-system changes

Reuse: `DataTable`, `Tabs` (secondary for run views, primary for list scope), `Pill`, `Count`,
`Menu`, `Dialog`, `ConfirmDialog`, `Toast`/`ToastProvider`, `KeyValue`, `PlanView`, `Markdown`,
`Diff`, `LogView`, `Stat`, `Meter`, `Skeleton`, `EmptyState`, `Banner`, `Tooltip`, `TextField`,
`Select`, `SegmentedControl`, `Checkbox`, `Mono`.

Variants and additions. Each row gets showcase specimens, tests, and an updated README row.

| Change | Kind | Props sketch |
|---|---|---|
| `DataTable` row navigation | variant | `rowHref?: (row) => string`. The row shows a hover state and the first `link` column renders as a row link. `selectedId?: string` marks master-detail selection (`aria-selected`). |
| `DataTable` column priority and alignment | variant | Column: `hideBelow?: "narrow"`, `align?: "start" \| "end"`, `width?: "min" \| "auto"` (space tokens). `stickyHeader?: boolean`. |
| `DataTable` toolbar and footer | variant | `toolbar?: ReactNode` (normally a `FilterBar`), `pagination?: { page, pageSize, total, onPage }` renders "1–50 of 412" with Previous/Next `Button`s. `loading?: boolean` renders the table `Skeleton`. `emptyAction?: ReactNode`. |
| `FilterBar` | new (structure); one shared component with the shell proposal | `{ search?: { value, onChange, placeholder }; children: filter controls; summary?: string; onClear?: () => void }`. Lays out and wraps controls, announces the result summary politely. |
| `PageHeader` resource variant | variant | `back?: { label: string; href: string; onClick? }`, `breadcrumb?: { label, href? }[]`, `status?: ReactNode` (a `Pill`), `meta?: ReactNode`, `titleFace?: "display" \| "text"` (text face for long resource titles). `actions` is unchanged. |
| `Button` as navigation | variant | `href?: string` renders an anchor with button styling for "Open", "Open draft ↗", "Back". External detection is shared with `Link`. |
| `Stepper` | new (planned in the gap analysis) | `{ label; steps: { id; label; state: "done" \| "current" \| "needs-you" \| "blocked" \| "failed" \| "skipped" \| "pending"; detail?; href?; onSelect? }[]; density?: "regular" \| "compact" }`. Compact is cells plus the current label for table rows. Every state carries an icon and a hidden word. Narrow screens use the vertical layout. |
| `Banner` next-step variant | variant | `tone="wait" \| "idle" \| "bad"`, plus `title?: string` ("Next") and `meta?: ReactNode` for the waiting-for and last-confirmed line. Keeps `action`. This avoids a new "NextAction" component. |
| `Tabs` overflow | variant | `overflow?: "wrap" \| "scroll"`. Run views use `scroll` so ten tabs stay on one line with edge fades, and the selected tab scrolls into view. |
| `Dialog` size | variant | `size?: "md" \| "lg"`. `lg` is for the questions dialog and the design editor. |
| `RadioGroup` | new (input), or `SegmentedControl` `layout="stacked"` with a revealed field | Needed for "Use the default / Answer" per question. Prefer the SegmentedControl variant if the owner agrees. |
| `PixelIcon` | assets | Add `chevron-left`, `chevron-right` and `external` in `brand/generate.py` (never hand-edit SVGs). |
| `RunCard` | retire | Superseded by the table row. Remove it from the inventory once no screen uses it, or keep it for the showcase example screen only. |

---

## 5. Problems in the current runs screens

Paths are under `control-center/web/src/`.

1. `screens/RunView.tsx:120` "Open run" is an inline `Link`, which looks like body text, used as the row's action.
2. `screens/RunView.tsx:77` back navigation is an inline "All runs" `Link` beside a bare `Mono` id. There is no back control or breadcrumb, and list state is lost.
3. `screens/RunView.tsx:78` `PageHeader` has no actions and no state; the title is the raw "Feature: …" in the display face (20-char limit).
4. `design-system/RunCard.tsx:54-58` renders the three next-action rows whenever `nextAction` exists, even with empty strings. `GET /runs?featuresOnly=true&includeCompleted=true` returns exactly that, which produces the owner's empty rows.
5. `screens/RunView.tsx:117-121` is an unbounded stack of cards with no filter, sort or pagination. `screens/RunView.tsx:110-114` is a stat strip of low-value counts.
6. `screens/RunView.tsx:119` shows raw status text (`run.status.replaceAll("_"," ")` gives "open"). `:101-102` maps closed runs to `idle`, never `ok` (Harvested).
7. `screens/RunView.tsx:118` shows `owned:false` internal convoys as runs (live: "input convoy for expens-cnu-plan-1") with the placeholder "Run metadata unavailable".
8. Server: `nextAction.advanceBy` leaks a bead id ("hq-wisp-3i0a; Gas City confirms the transition", live `/runs/expens-cnu`). It should name the role and carry a `sessionId` for linking.
9. `screens/RunView.tsx:80-85` defines the tab set before `kind` is known, so tabs appear late and reorder. There are no Questions, Verification or Tokens tabs. `:95` shows an "unavailable" EmptyState instead of hiding the tab.
10. `screens/RunView.tsx:87-89` attaches questions to the top of Progress only, so they are invisible from every other tab.
11. `screens/RunProgress.tsx:73,76,81-82` show raw enums: phase "planning", next action "active", flow "full", mode "manual". `:123` shows unit status raw, and `:129` shows gate outcome raw text instead of a `Pill`.
12. `screens/RunProgress.tsx:125-137` prints every gate attempt with its own `KeyValue`, table, action row and `LogView`, which gives a long vertical page.
13. `screens/RunProgress.tsx:141-144` stacks Rework, Manual QA and Abort as extra panels and a bare button under Progress, so there is no single action place. `screens/AbortRun.tsx:25` labels the button "Abort expens-cnu" with the raw id.
14. `screens/RunProgress.tsx:64`, `RunChanges.tsx:45`, `ManualQA.tsx:72` and `RunView.tsx:115` all have per-panel Refresh buttons; the panel polls instead of using `/api/v1/events`.
15. `screens/RunDesign.tsx:85` Approve runs immediately, with no confirmation, and starts paid implementation. `:88-89` Send back also has no confirmation, and its note field sits inline. `:80-90` puts the actions below the whole document, so the operator scrolls past the design to decide.
16. `screens/RunDesign.tsx:60` returns `null` when the design is unavailable, which leaves a blank tab. `:67` shows a raw phase pill, and planning gets the `idle` tone where the vocabulary says `wait`.
17. `screens/RunChanges.tsx:58` gives every file status the `idle` tone. `:59` renders each path as a `Button` (one button per row as the selector) instead of row selection.
18. `screens/RunQuestions.tsx:71` labels questions as raw "Q1" ids. `:76` shows a raw ISO timestamp. `:89` "Use the proposed default for questions I leave empty" makes empty mean default, which is easy to submit by accident.
19. `screens/RunEnvironment.tsx:54` shows a raw state word. `:56` Stop preview has no confirmation, though it removes isolated data.
20. `screens/GateActions.tsx:34` Retry has no confirmation. `:34-35` builds labels from raw ids ("Retry sync-api · test · attempt 2"). `:49` shows results as a `Banner`.
21. `screens/ManualQA.tsx:76` Start Manual QA has no confirmation, though it spends tokens. `:79` shows the state raw. `:89` nests an Abort per report. `:96` Send failed criteria to rework has no confirmation, though `ReworkRun` confirms the same action.
22. `screens/ReviewFeedback.tsx:53` hides comments behind a "Read review comments" button. `:65` Address selected has no confirmation.
23. `screens/ReworkRun.tsx:31-36` keeps the rework form permanently open as a panel. `:34` asks for unit ids as free-text tags instead of offering the run's units.
24. `main.tsx:11-15` never mounts `ToastProvider`, so every result in these screens is an inline `Banner` (`AbortRun.tsx:31`, `RunTerminal.tsx:32`, `GateActions.tsx:49`).
25. `App.tsx:66` only allows the tab ids progress, design, environment, changes and terminal, so new tabs need route support. `App.tsx:108` says "all features" while the nav says Runs. (For the shell designer: `App.tsx:67-70` never sets `sessionId`, so `#/agents/<id>` cannot open a session.)

---

## 6. API and parity changes this needs

Contract first in `api/openapi.yaml`, then `make generate`. Every new read also goes to MCP `list_runs`/`get_run` and the CLI `status`/`show`, to keep feature parity.

- `Run`: add `phase`, `updatedAt`, `finishedAt`, `flow`, `mode`, `tokens` (derived from SQLite usage) and `outcome` (`harvested | aborted | failed`).
- `RunNextAction`: add `owner` (`operator | agent | gate | system | none`), `operatorAction` (`answer_questions | review_design | resolve_gate | inspect_block | none`), `pendingCount` and `sessionId`. The panel then picks buttons from enums and never parses sentences. Never return empty strings: omit the object instead.
- `listRuns`: add `scope=active|finished` (default active), `kind`, `q`, `limit`, `cursor`, and a response `counts {needsYou, active, finished}` plus `nextCursor`. Exclude `owned:false` unless `includeUnmanaged=true`.
- `RunDetail`: add `stages[]` (`key, label, state, at?, detail?`), derived in `internal/livestate` from gc and beads state.

---

## 7. Phased implementation plan

Each step ships on its own, with tests updated (`*.test.tsx` next to each screen, `__tests__/` for components) and the showcase and README inventory updated.

**Step 1: stop the bleeding (S, no API change).**
Mount `ToastProvider`. Add a `runWords.ts` map from phase, state and outcome to vocabulary words and tones. Guard empty `nextAction` fields. Hide `owned:false` and legacy convoys. Replace "Open run" with a `Button`. Add confirmations to Approve, Send back, Address comments, Start QA, QA rework, Retry gate and Stop preview. Move results to Toasts.
Files: `main.tsx`, `screens/runWords.ts` (new), `RunView.tsx`, `RunDesign.tsx`, `ReviewFeedback.tsx`, `ManualQA.tsx`, `GateActions.tsx`, `RunEnvironment.tsx`, `AbortRun.tsx`, `RunTerminal.tsx`, `design-system/RunCard.tsx`, and their tests.

**Step 2: runs list as a table (M, no API change).**
Build the DataTable variants (`rowHref`, `hideBelow`, `align`, `toolbar`, `loading`) and `FilterBar`, and give `Button` an `href`. Add Tabs for Needs you, Active and Harvest. Needs you is computed client-side from `nextAction.state` (waiting or blocked). Harvest reads `featuresOnly&includeCompleted` for now. Filters go in the hash query and `runPreferences.ts`. The list row opens the Answer dialog in place.
Files: `design-system/DataTable.tsx/.module.css`, `FilterBar.tsx` (new), `Button.tsx`, `index.ts`, `README.md`, `showcase/specimens*.tsx`, `__tests__/`; `screens/RunView.tsx`, split into `screens/RunsList.tsx` and `screens/RunDetail.tsx`; `screens/RunQuestions.tsx` (export the dialog as `AnswerQuestionsDialog`); `screens/runPreferences.ts`; `App.tsx`.

**Step 3: run detail structure (M, no API change).**
Add the PageHeader resource variant (back, breadcrumb, status, meta), the state-driven header actions and `Menu`, the next-step `Banner` variant, and Tabs `overflow="scroll"`. Add the Questions and Verification tabs, moving the gate code out of `RunProgress`. QA and Draft & feedback become tabs. Rework becomes a header Dialog with a unit checklist. Abort moves to the Menu. Extend the routes and keep the old bookmarks working. Add `PixelIcon` chevron and external icons.
Files: `design-system/PageHeader.tsx/.module.css`, `Banner.tsx`, `Tabs.tsx/.module.css`, `Dialog.tsx` (size), `brand/generate.py`, `design-system/brand.ts`; `screens/RunDetail.tsx`, `RunProgress.tsx`, `RunVerification.tsx` (new, from `RunProgress` and `GateActions`), `RunQuestions.tsx`, `ReworkRun.tsx`, `ReviewFeedback.tsx`, `ManualQA.tsx`, `AbortRun.tsx`, `App.tsx`.

**Step 4: Design & approval and Answer dialog polish (S–M).**
Put the decision panel above the document and the editor in a `Dialog size="lg"`. Build the per-question default-or-answer control (a `SegmentedControl` stacked variant or a `RadioGroup`).
Files: `screens/RunDesign.tsx`, `screens/designPlan.ts`, `screens/RunQuestions.tsx`, `design-system/SegmentedControl.tsx` (or `RadioGroup.tsx`), and tests.

**Step 5: server-side list and next-action contract (M).**
Make the §6 additions to `Run`, `RunNextAction` and `listRuns`. Needs you counts and Harvest pagination then come from the server, and the Tokens column fills in. Fix the bead-id leak in `advanceBy`.
Files: `api/openapi.yaml`, `internal/apigen` (generated), `internal/livestate/run_status.go` and the list builder, the store usage query, `internal/mcpserver/server.go` (`list_runs` params), `commands/status/run.sh`, `docs/operator-actions.md`; web `RunsList.tsx`.

**Step 6: lifecycle stepper (M).**
Add `RunDetail.stages` in livestate, the `Stepper` component (regular and compact), Progress tab placement and the list Stage column. Make CLI `show` and MCP `get_run` print the stages.
Files: `api/openapi.yaml`, `internal/livestate/*`, `internal/mcpserver/server.go`, `commands/show/run.sh`, `design-system/Stepper.tsx/.module.css`, specimens, tests, README; `screens/RunProgress.tsx`, `RunsList.tsx`.

**Step 7: Tokens and Changed files tabs (S–M, existing endpoints).**
The Tokens tab reads `/usage/report?run=`, `/usage?group=unit&run=` and `/budgets?run=`. Changed files becomes master–detail with row selection and status tones.
Files: `screens/RunTokens.tsx` (new; reuses pieces of `FormulaUsage.tsx`), `screens/RunChanges.tsx`, `design-system/DataTable.tsx` (`selectedId`).

**Step 8: live updates (M; shared with the shell proposal).**
Subscribe to `/api/v1/events` once, add a `FreshnessIndicator` in the header, and remove the per-panel Refresh buttons and 15 s polls in the runs screens.
Files: `api/events.ts` (new), `RunsList.tsx`, `RunDetail.tsx`, `RunProgress.tsx`, `RunChanges.tsx`, `ManualQA.tsx`.

Steps 1–3 fix every complaint in the screenshots without touching the API. Steps 5–6 make "Needs you" and the stepper authoritative and give the CLI and MCP the same view.
