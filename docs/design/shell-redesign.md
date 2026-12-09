# Control center redesign: shell, Automations, Agents, Guzzoline, Health, Settings

Scope: global shell and navigation, every area except Runs, and a design-system audit of the whole web UI. This builds on `cc-gap-analysis.md` and does not repeat it. Runs and run detail are covered in `design-runs.md`. The shared rules below are the contract between the two proposals.

Paths are relative to `control-center/web/src/` unless stated otherwise.

---

## 0. Diagnosis in one paragraph

The parts are good: the design system is strict and well tested. What is missing is a **page grammar**. Each screen decides on its own where actions go, how it refreshes, how it reports errors and how it moves to a sub-view. So Automations stacks two panels with their own Refresh buttons, puts sub-views behind underlined links, and swaps whole lists for editors in place. Tabs exist (`Tabs` secondary is used in `App.tsx:92` and `:99`), but only on two pages that are reached through text links. The fix is one page template that every area follows:

```
PageHeader  [back link]  TITLE  [status]          [freshness] [secondary] [PRIMARY]
Tabs (page) Rules | History | Schedule                     ← real links, one URL each
Banner      (only for a standing condition of this page; short message + Details)
Content     Toolbar (filters · count) → DataTable / panels
Overlays    Dialog wizards · ConfirmDialog · Toasts (bottom-right)
```

---

## 1. Information architecture

### 1.1 Left navigation (unchanged order, new affordances)

| Nav item | Count on the tab (`Count`) | Opens |
|---|---|---|
| Runs | runs waiting on the operator | `#/runs` (see design-runs.md) |
| Agents | live sessions | `#/agents` |
| Automations | paused or failing automations | `#/automations/rules` |
| Guzzoline | — (a budget warning shows a `bad` count of 1) | `#/guzzoline/spend` |
| Health | failing checks | `#/health/storage` |
| Settings | — | `#/settings/access` |

The sidebar footer gains two small items: **connection freshness** (Live / Reconnecting / Offline, from the `/api/v1/events` stream) and **context** (`city · rig`) once the rig context from gap #7 lands. Missing counts are left out, never shown as 0.

### 1.2 Tabs per area

A **tab** is a different view with different data or columns. A **filter** narrows the same table and lives in the Toolbar. Every tab has its own URL.

| Area | Page header (title · status · primary action) | Tabs |
|---|---|---|
| Automations | AUTOMATIONS · — · **New automation** | **Rules** · **History** · **Schedule** |
| Automation detail | back "Automations" · name · enabled `Switch` + `Pill` · **Run now** (Code Review) · Edit · `Menu` (Remove) | **Activity** · **Settings** |
| Agents | AGENTS · — · none (agents are started by runs) | none. Filters: Live / Needs attention / All |
| Agent session | back "Agents" · session name · state `Pill` · **Open local session** (local only) · Stop session (danger) | none. Panels: Work, Runtime |
| Guzzoline | GUZZOLINE · — · tab-dependent (Budgets: **Edit limits**; Prices: **Add price**) | **Spend** · **Formulas** · **Budgets** · **Prices** |
| Guzzoline run | back "Guzzoline" · run title · — | none. Units table and agent attempts table |
| Health | HEALTH · overall `Pill` · **Back up database** | **Storage** · **Maintenance** · **Readiness** |
| Settings | SETTINGS · — · tab-dependent (Devices: **Pair a device**) | **Access** · **Devices** · **Preferences** · **Project** |

Notes on the choices:
- **Guzzoline keeps Formulas as its own tab.** Spend-by-formula, per-agent attempts and handoff wait are a separate view required by AGENTS.md. Today they are stacked on top of Spend (`Guzzoline.tsx:18`).
- **Settings uses Preferences, not Appearance.** The design system keeps one `ThemeToggle`, in the shell. Preferences holds the per-device default design approval (`RunSettings.tsx`) and a line pointing to the theme toggle.
- **Health › Maintenance is a tab, not a destination.** This follows AGENTS.md: the old `#/settings/maintenance` bookmark opens `#/health/maintenance`. Readiness shows the service's own dependency checks (gc and SQLite, gc version against the pack floor) and the doctor and preflight checks, run on demand with Run checks.
- **Automations › Schedule is read-only.** It lists every gc order in the city. An Owner column marks each row "Automation", linking to its rule, or "City" (pack maintenance). The default filter is Automations only.

### 1.3 URL scheme

Hash routes stay; the misspelled `automatizations` prefix goes.

```
#/agents                      #/agents/<sessionId>
#/automations/rules[?type=review|qa&state=enabled|disabled|paused&q=]
#/automations/rules/<name>[/settings]          (detail; Activity is default)
#/automations/history[?rule=<name>&verdict=&page=N]
#/automations/schedule[?owner=automation|city|all]
#/automations/new             (type picker dialog over Rules)
#/automations/new/code-review | /new/qa         (wizard dialog over Rules)
#/automations/rules/<name>/edit                 (wizard dialog over detail)
#/guzzoline/spend[?by=day|track|role|model|run]  #/guzzoline/formulas
#/guzzoline/budgets  #/guzzoline/prices  #/guzzoline/runs/<runId>
#/health/storage | /maintenance | /readiness
#/settings/access | /devices | /preferences | /project| /devices | /preferences
```

Rules:
- **Tab changes push history.** They are hash assignments, so Back returns to the previous tab.
- **Filter changes replace history** (`history.replaceState`), so Back does not walk through every filter keystroke.
- **Dialogs that have a URL** (`/new`, `/edit`) close with `history.back()` when the dialog was opened in-app. Opened from a bookmark, they replace the URL with the parent.
- **A bare area URL** (`#/automations`, `#/health`) redirects with `location.replace` to its first tab.
- **One alias table**, replacing the regex chain in `App.tsx:42`, maps old bookmarks with `replace`: `features…→runs…`, `witness→automations/rules?type=review`, `automatizations→automations/rules`, `automatizations/code-review/history→automations/history`, `automatizations/scheduled→automations/schedule`, `settings/maintenance→health/maintenance`, `settings/network→settings/access`, `guzzoline→guzzoline/spend`.
- Routing moves out of `App.tsx` into `routes.ts`, a declarative table of pattern → screen, title and nav item, with one `useRoute()` hook. `document.title` reads "Rules · Automations · Bullet Farm".

---

## 2. Global patterns

### 2.1 Freshness instead of Refresh buttons

- **One data layer:** `api/resource.ts` provides `useResource(key, url, { events })`, a small keyed cache.
  - Each screen subscribes to the SSE event types that invalidate it: `order.*` for Rules and Schedule, `run.*` for Agents and Budgets, `source.error`/`source.recovered` for all.
  - When SSE is down, it falls back to visibility-aware polling every 15 s, as `api/reviewOrders.ts:42` does today.
  - A refresh never replaces data with a spinner.
- **One indicator per page:** `PageHeader` gets a `freshness` slot showing **Freshness**: `● Live · updated 14:02:31`, `◌ Refreshing`, `◐ Stale since 14:01 (gc unreachable)`, `⊘ Offline`.
  - It is the **only** manual refresh: an `IconButton` "Refresh now" inside the indicator.
  - Every per-panel Refresh button is deleted (list in §4.3).
- **Stale data stays visible.** When a refresh fails after a successful read, the indicator turns Stale and the data stays on screen. A Banner appears only if the page has never loaded.

### 2.2 Errors: short message, expandable detail

- **API.** Add optional `detail` to the `Error` schema (`api/openapi.yaml:1498`). The server puts gc's stderr there, and `message` stays one sentence: "Gas City could not be read." Today it is "Gas City could not be read: <multi-line stderr>" (`internal/server/api.go:180`).
- **Client.** One `api/client.ts` with `request()` throws an `ApiError {code, message, detail, status}`. It replaces the five copies in `Agents.tsx:11`, `Health.tsx:20`, `NetworkSettings.tsx:9`, `api/reviewOrders.ts:6` and `api/qaOrders.ts:6`.
- **Display.** `Banner` gets a `detail` prop. It renders a collapsed **Disclosure** "Technical details" with a copyable `Mono` block. The banner message is clamped to one sentence.
- **Placement:**

  | Failure | Shown as |
  |---|---|
  | Page never loaded | Banner under the tabs + Retry button |
  | Refresh failed | Freshness turns Stale, no banner |
  | Action inside a dialog | Banner inside the dialog, `focusOnChange` |
  | Row or header action | Toast `bad` that stays until dismissed, with Details |

- **Containment.** Each tab panel is wrapped in an **ErrorBoundary**, so a crashing view shows an EmptyState with "Reload view" and the shell stays alive.

### 2.3 Loading and empty

- **First load:** `Skeleton` in the shape of what is coming (`table` for lists, `card` for stat strips). `Loader` is for inline busy text only.
- **Empty:** `EmptyState` with icon, one sentence, and the same primary action as the header. Example: Rules → "NO AUTOMATIONS · Automations review pull requests or run AI Manual QA when a draft becomes ready." [New automation]. A filtered-empty table says "No rules match these filters" and offers a **Clear filters** button.

### 2.4 Toasts

Mount `ToastProvider` in `main.tsx`. Every action result is a toast naming the object:
- "Code Review for acme/widgets enabled."
- "Backup saved: bf-2026-12-08.db."
- "Price for model X saved; 1,204 responses re-costed."

The inline success Banners go: `Guzzoline.tsx:50`, `Budgets.tsx:96`, `Health.tsx:206`, `Agents.tsx:131`. Add an optional `detail` to `useToast().show` for failures.

### 2.5 Confirmations

The rule: **anything that advances work, spends tokens, writes to a forge, widens network exposure or destroys data confirms in a modal.** A modal edit Dialog whose primary button states the consequence counts as the confirmation; do not stack a ConfirmDialog on it.

| Action | Today | Proposed |
|---|---|---|
| Enable a Code Review / QA automation | applies on toggle (`ReviewOrders.tsx:83`, `QAOrders.tsx:43`) | ConfirmDialog: "Enable Code Review for acme/widgets? Every 5 min it reviews up to 5 eligible changes and **posts findings** / records findings only." Disable applies at once with a toast. |
| Run now (sweep) / Review a change | not available / runs at once (`ManualReview.tsx:37`) | Dialog with Preview (dry run, free) then "Start review" as the stated consequence |
| Remove automation | confirms | keep; danger |
| Save edited automation that switches report → post | silent | wizard review step shows the change; primary "Save and post findings" |
| Stop agent session | confirms | keep |
| Set model price | inline form, no confirm (`Guzzoline.tsx:54-56`) | Edit Dialog; primary "Save price and re-cost history" |
| Change a budget limit | inline form (`Budgets.tsx:103-106`) | Edit Dialog; primary names the consequence: "Raise limit — releases 2 waiting steps" |
| LAN listen on/off | applies on toggle (`NetworkSettings.tsx:61`) | ConfirmDialog. On: "Other devices on your network can reach the panel after restart; they still need pairing." Off: "Paired devices lose access after restart." |
| Back up database | runs at once | keep (non-destructive); toast |
| Reset history / clean worktrees / revoke device | confirm | keep |

### 2.6 Naming

The product says **automation**. "Watch" disappears. "Order" survives only where gc's file is the subject: the CLI, the Schedule tab's "gc order" column, and the hint under the name field.

| Old | New |
|---|---|
| New Automations / Configure Code Review | New automation / Code Review automation |
| Configured automations, Watches | Rules (tab) |
| Edit watch / Save watch / Remove watch | Edit / Save changes / Remove automation |
| Review now | Run now (sweep the rule) · Review a change |
| Scheduled orders / City orders | Schedule (tab) |
| Order name | Name, with hint "Saved as review-<name> in the city's orders/" |
| Sweep interval / Polling interval | Check every |
| All automatizations / All agents / All runs (body links) | back link in PageHeader |
| "Feature" column in Agents | Run |
| Token spend / Model prices | Spend / Prices |

State words go through one map, `screens/vocabulary.ts`, into the four tones. That replaces raw enums such as `state` in `Agents.tsx:51`, `status` in `Health.tsx:57,61,124`, `Budgets.tsx:99` and `ReviewHistory.tsx:20`, and `trigger` in `Automatizations.tsx:97`.

---

## 3. Wireframes

### 3.1 Automations › Rules

```
┌──────────┬──────────────────────────────────────────────────────────────────────────┐
│ ▣ BULLET │ AUTOMATIONS                          ● Live · 14:02  ⟳   [+ New automation]│
│   FARM   │ ─────────────────────────────────────────────────────────────────────────│
│          │  Rules (3)   History   Schedule                                           │
│ Runs   2 │ ═════════                                                                 │
│ Agents 4 │ ┌ Problem  Code Review for acme/widgets is paused after 3 failed checks.  ┐│
│▶Automat 1│ │          ▸ Technical details                              [Resume…]     ││
│ Guzzol.  │ └─────────────────────────────────────────────────────────────────────────┘│
│ Health   │ Type [All ▾]  State [All|Enabled|Disabled|Paused]  [Search repository…]  3 │
│ Settings │ ┌────────┬──────────────────┬─────────────────────┬────────┬─────────┬────┐│
│          │ │Type    │Repository        │Trigger              │Enabled │Last     │    ││
│          │ ├────────┼──────────────────┼─────────────────────┼────────┼─────────┼────┤│
│          │ │◆ Code  │acme/widgets      │New PR/MR · target   │[●  ] On│12 min · │[⋯] ││
│          │ │  Review│GitHub · review-… │main · every 5 min   │PAUSED  │fail     │    ││
│          │ │        │report only       │                     │        │         │    ││
│          │ │✓ AI    │acme/storefront   │Draft → ready for    │[  ○]Off│never     │[⋯] ││
│          │ │  QA    │GitLab · qa-store │review · every 5 min │        │         │    ││
│          │ └────────┴──────────────────┴─────────────────────┴────────┴─────────┴────┘│
│ ● Live   │                                                                            │
│ city·rig │                                                    ┌ Done ─────────────┐  │
└──────────┴────────────────────────────────────────────────────┤ Code Review for … ├──┘
```

- **Repository** is a link to the rule detail (navigation to a resource). The second line shows forge, rule name and post/report mode.
- **Enabled** is a `Switch` with words. Turning it on opens the confirmation.
- **Last activity** needs API fields `lastActivityAt` and `lastOutcome` on `ReviewOrder`/`QaOrder`, derived from SQLite review and run history. Until they exist, the column is omitted, not shown blank.
- **Row `Menu`:** Run now (Code Review only), Review a change…, Edit, Remove automation (danger).
- **Phone (<40rem):** the table scrolls inside itself. Type and Trigger collapse into the Repository cell's second line.

Automation detail (`#/automations/rules/review-widgets`):

```
← Automations
REVIEW-WIDGETS   [●  ] Enabled   ENABLED      ● Live  ⟳   [Edit] [⋯]  [▶ Run now]
 Activity   Settings
═══════════
Stat: Reviews 7 days 12 · Findings posted 31 · Cost 7 days $4.10 · Last check 2 min ago
DataTable (History filtered to this rule): Change · Reviewed · Verdict · Findings · Posting · Cost
```

The Settings tab is a read-only KeyValue of every field (repository, trigger, filters, limits); Edit opens the wizard there.

**New automation** opens a Dialog over Rules: two square **RunTypeCard** cards with pixel art, in the automation variant (§4.4).

```
┌ NEW AUTOMATION ───────────────────────────────────────────── [×] ┐
│ ┌──────────────────────┐   ┌──────────────────────┐              │
│ │  ▓▓ (reviewer art)   │   │  ▓▓ (QA art)         │              │
│ │  CODE REVIEW         │   │  AI MANUAL QA        │              │
│ │  Reviews eligible    │   │  Tests the finished  │              │
│ │  PRs/MRs.            │   │  feature hands-on.   │              │
│ │  Trigger: new or     │   │  Trigger: a draft    │              │
│ │  updated PR/MR       │   │  becomes ready       │              │
│ │  Result: findings,   │   │  Result: QA report   │              │
│ │  posted or recorded  │   │  on the run          │              │
│ │           [Choose]   │   │           [Choose]   │              │
│ └──────────────────────┘   └──────────────────────┘              │
│                                             [Cancel] [Continue]  │
└──────────────────────────────────────────────────────────────────┘
```

The wizards run in the same Dialog, with a Stepper:

- **Code Review:** ① Repository → ② What to review (filters) → ③ How (mode, check every, limits, in a "Limits" Disclosure) → ④ Verify (dry-run preview of matching changes, from `dispatch_review` with `dryRun`) → ⑤ Review & create.
- **AI Manual QA:** ① Repository → ② Schedule → ③ Review & create.

"Create" leaves the rule disabled, as today. The review step offers a secondary "Create and enable…" that goes through the enable confirmation.

### 3.2 Agents

```
AGENTS                                                    ● Live · 14:02  ⟳
Show [Live | Needs attention | All]   Role [All ▾]   [Search…]                4 sessions
┌────────────────────────┬──────────┬──────────┬────────────┬───────────────┬───────────┐
│Session                 │Role      │State     │Run · unit  │Last active    │Rig        │
├────────────────────────┼──────────┼──────────┼────────────┼───────────────┼───────────┤
│architect-3i0a          │Architect │RUNNING   │wid-4kq     │2 min ago      │widgets    │
│hands-7k2p              │Hands     │QUIET 18m │wid-4kq · 2 │18 min ago  ⚠  │widgets    │
│reviewer-x1             │Reviewer  │ASLEEP    │—           │1 h ago        │widgets    │
└────────────────────────┴──────────┴──────────┴────────────┴───────────────┴───────────┘
```

- **Session** and **Run** are links. Session opens the read-only session detail; Run opens the run.
- **Needs attention** shows failed-create, quarantined, and active sessions quiet longer than 15 min. The threshold is a client constant shown in the hint.
- **The raw 10-state `Select` goes** (`Agents.tsx:63,74`), replaced by the three-way `SegmentedControl`.

Session detail:

```
← Agents
ARCHITECT-3I0A   RUNNING        ● Live ⟳   [Open local session]  [Stop session]
Panel WORK:    Task · Run (link) · Unit · Bead · Last active · Spend so far (link → Guzzoline run)
Panel RUNTIME: Session ID · Runtime session · Template · Provider · Working dir (Mono block) · Created
```

### 3.3 Guzzoline › Spend

```
GUZZOLINE                                                 ● Live · 14:02  ⟳
 Spend   Formulas   Budgets   Prices
══════
┌ Today ────────┐┌ Last 7 days ──┐┌ Last 30 days ─┐┌ Unpriced ─────┐
│ 1.2 M tokens  ││ 8.4 M tokens  ││ 31 M tokens   ││ 3 % of tokens │
│ $2.10         ││ $14.80        ││ $52.00        ││ add prices →  │
└───────────────┘└───────────────┘└───────────────┘└───────────────┘
Break down by [Day | Track | Role | Model | Run]      Range [7 d | 30 d | All]
┌ Chart: stacked input / output / cache read / cache write ──────────────────────┐
└────────────────────────────────────────────────────────────────────────────────┘
DataTable: Label · Tokens · Cost · Share   (By Run: Run (link → #/guzzoline/runs/<id>) · Track)
```

- **The Range control needs `from`/`to` on `/api/v1/usage`.** Until then, show only "All recorded" and leave the control out.
- **"add prices →"** is a link to the Prices tab.
- **Budget banner.** A budget warning shows a Banner above the stats with a Button "Edit limits", which opens the Budgets tab's edit Dialog.

Budgets tab:
- A Meter per scope (run default, today, Code Review today).
- A DataTable of per-run overrides with a Run picker (Select of active runs). It replaces the "Run ID" free text and "Inspect budgets" button (`Budgets.tsx:93-94`).
- "Edit limits" opens a Dialog.

Prices tab:
- A DataTable with a row Menu (Edit) and header action "Add price".
- Both open a Dialog with the five rates.

### 3.4 Health

```
HEALTH   OK                                ● Checked 13:56 ⟳        [Back up database]
 Storage   Maintenance   Readiness (0)
═════════
Grid of Stat: Database 4.1 MiB (+120 KiB / 24 h) · Artifacts 35 KiB · Backups 0 · Latest backup never
Panel DATABASE:  KeyValue (main, WAL, journal, schema) + DataTable tables/indexes (sortable)
Panel ARTIFACTS: DataTable area · location · files · size · growth (growth window as Tooltip)
```

- **Maintenance tab:**
  - "Retention" panel: KeyValue of retention, sample and log rotation policies.
  - "Stale worktrees" panel: DataTable with run, branch, checkout and age; panel action "Clean stale worktrees" (danger, confirm).
  - "Derived history" panel: "Reset derived history" (danger, confirm).
- **Readiness tab:** a "Control center" panel with a DataTable of the service's checks (Check · Result `Pill` · Detail · Fix): gc, SQLite and the gc version against `requires_gc`. A "Doctor and preflight" panel with a Run checks action: each source's state, command and check time, then one DataTable (Source · Check · Result `Pill` · Message · Suggested fix). A run in progress is the one banner, with how many sources finished; the outcome is a toast.

### 3.5 Settings

```
SETTINGS                                                        [Pair a device] (Devices tab)
 Access   Devices (2)   Preferences
════════
Access:      Panel LISTEN ADDRESS: KeyValue now / at next start · Switch "Allow LAN access" (confirms)
             Banner wait "Restart the control center to apply." when they differ
Devices:     DataTable Name · Paired · Last seen · Address · This device · [Revoke] (danger, confirm)
             Pair a device → Dialog with PairDevice; if LAN is off the Dialog explains and offers
             a button "Open Access settings"
Preferences: Panel NEW FEATURES: default design approval (SegmentedControl) · line "Theme: top-bar toggle"
Project:     Panel PROJECT PROFILE: KeyValue state Pill · shown source · digest · what gates run · rig commit
             [Discover again…] (confirm: spends tokens) [Edit] [Verify] [Approve…] (confirm: changes every gate)
             Panels LANGUAGES AND AREAS, COMMANDS (DataTables), VERIFICATION (DataTable outcome · exit ·
             duration · left changes, failure Banner, LogView while running), CONFIRMED PROFILE when it differs
```

The project profile lives in Settings because it is the rig's configuration
rather than storage (Health) or a run. A failed feature dispatch caused by an
unconfirmed profile links to this tab.

---

## 4. Design-system conformance audit

### 4.1 Links used where a button or navigation affordance belongs

| Where | Problem | Fix |
|---|---|---|
| `screens/Automatizations.tsx:17-18` | sub-views as inline links at the bottom | page Tabs |
| `screens/Automatizations.tsx:89`, `App.tsx:91`, `screens/Agents.tsx:127`, `screens/RunView.tsx:77` | "All …" back links styled as body text | `PageHeader back` |
| `App.tsx:109` | 404 says "all features" in a sentence | EmptyState action, Button `href` "Back to Runs" |
| `screens/ReviewPauseBanners.tsx:6` | Banner action is a Link; message embeds a CLI command | Button "Resume…" (confirm), Disclosure for the CLI equivalent |
| `screens/Budgets.tsx:61` | Banner action is a Link "Manage budget" | Button "Edit limits" |
| `screens/RunView.tsx:120` | "Open run" link as card action | defer to design-runs.md |
| `screens/Spend.tsx:32,44`, `screens/FormulaUsage.tsx:42-43` | Buttons used as navigation (drill-down, back) | links to `#/guzzoline/runs/<id>` + PageHeader back |

### 4.2 Raw HTML, raw values, duplicated helpers

- Raw `<p>`: `screens/Automatizations.tsx:26,30`, `screens/NewRun.tsx:182,249`. Add a **Text** component.
- Hand-written tabpanel `<div>`: `App.tsx:94,101`, `screens/RunView.tsx:86`. Add a **TabPanel** export from `Tabs.tsx`.
- Raw CSS values:
  - `letter-spacing: 0.06em` in `design-system/Banner.module.css:34` and `Toast.module.css:51` → token `--bf-tracking-label`.
  - `color-mix(... 70%, transparent)` in `design-system/Dialog.module.css:16` → token `--bf-backdrop` with Night and Day values.
- `40rem` appears in 25 module files. Document it as `--bf-bp-narrow` in `tokens.css` comments, and add a rules test that only `40rem` and `56rem` appear in media queries.
- Duplicated helpers:
  - three money formatters: `screens/Spend.tsx:7`, `FormulaUsage.tsx:7`, `ReviewHistory.tsx:8`
  - bytes and dates in `Health.tsx:29-54`
  - ad-hoc `toLocaleString()` dates in `Agents.tsx:149-150` and `Devices.tsx:49-50`

  These become `format.ts`, plus a **Timestamp** component: relative time with the absolute time in a Tooltip.
- Five copies of the fetch error handling (listed in §2.2).

### 4.3 Inconsistent component use

- **Per-panel Refresh buttons**, all removed: `Automatizations.tsx:91`, `ReviewOrders.tsx:65`, `QAOrders.tsx:31`, `Agents.tsx:70,128`, `Devices.tsx:44`, `FormulaUsage.tsx:39`, `Spend.tsx:30`, `Health.tsx:205`. Run screens: `RunView.tsx:115`, `RunProgress.tsx:64`, `RunChanges.tsx:45`, `ManualQA.tsx:72`.
- **Lists as card stacks instead of DataTable:** `ReviewOrders.tsx:69-84` and `QAOrders.tsx:34-43` (`OrderCard`); `Devices.tsx:48` (`DeviceRow`).
- **Views replaced in place instead of a Dialog:** `ReviewOrders.tsx:53-54` (ManualReview and the editor replace the list while the QA panel stays below); `QAOrders.tsx:25`; `Automatizations.tsx:37-71` (wizards as full pages, no Stepper).
- **Type picker built from Panels:** `Automatizations.tsx:22-34` uses Panels plus `<p>` where it should use `RunTypeCard` like New run.
- **Missing empty state:** `QAOrders.tsx` has none; zero QA rules render an empty panel.
- **Actions placed inside panels** instead of the header: `Agents.tsx:152-157`, `Health.tsx:239-242,253`, `Pairing.tsx:29`.
- **Explanatory text styled as status Banners:** `FormulaUsage.tsx:75` (`handoffMethod`), `NetworkSettings.tsx:60`. Use Text or a Field hint.
- **Hand-made pagination:** `ReviewHistory.tsx:50-53` → DataTable `pagination`.
- **Panel title repeats the tab name:** `ReviewHistory.tsx:46`, `Guzzoline.tsx:48`.
- **Inconsistent casing:** `Devices.tsx:47` hard-codes "NO PAIRED DEVICES" in capitals; the display face already uppercases.
- **Free text where a picker belongs:** rig in `ReviewOrderEditor.tsx:61` and `QAOrderEditor.tsx:45`; run ID in `Budgets.tsx:93`.
- **Error-swallowing generic messages:** `Devices.tsx:17,21`, `NetworkSettings.tsx:30`.
- **Feeds hoisted into App with mode juggling:** `App.tsx:43-46`. Replaced by `useResource`.

### 4.4 Components and variants to add or change

Prefer variants; there are only five new components.

| Change | Kind | Purpose |
|---|---|---|
| `Tabs` variant **`page`** + `TabPanel` | variant | Real links (`aria-current="page"`) with the secondary underline look and `Count`; sits under PageHeader. `secondary` stays for in-panel, URL-less switches. |
| `PageHeader` slots: `back`, `status`, `freshness`, `tabs` | variant | One page template; back is a `Link` variant `back` (arrow icon, standalone). |
| `Link` variant **`back`** | variant | Navigation that looks like navigation. |
| `Button` with `href` | variant | Calls to action that navigate (EmptyState, Banner) while keeping the button look. |
| `Banner` `detail` prop; `Toast` `detail` option | variant | Short message plus technical details. |
| `DataTable` `toolbar`, `loading`, `pagination`, `empty` as node | variant | Filters/count bar, skeleton first load, paging, empty with Clear filters. |
| `RunTypeCard` `trigger` prop and automation kinds | variant | Square pixel-art cards for New automation. |
| **Disclosure** | new | Technical details, wizard "Limits", CLI equivalents. |
| **Freshness** | new | Live / refreshing / stale / offline + refresh IconButton. |
| **Text** | new | Prose: body, muted, small. Ends raw `<p>`. |
| **Timestamp** | new | Relative time with absolute time in a Tooltip. |
| **ErrorBoundary** | new | Per-tab containment built on EmptyState. |
| **Stepper** | new, shared with design-runs.md | `wizard` variant here; `lifecycle` variant for runs. One component. |
| `OrderCard` | retire | Replaced by the Rules table; remove its README row. |
| tokens `--bf-tracking-label`, `--bf-backdrop` | tokens | Remove the raw values; contrast checked in both themes. |

Every addition gets a showcase specimen, tests and an inventory row, as `inventory.test.ts` requires.

---

## 5. Phased plan

Each step ships on its own, ordered by operator value. Each step keeps CLI/MCP parity where it adds an action.

**Phase 1: Automations page fixes the complaint (S–M)**
1. Add the `Tabs` `page` variant + `TabPanel`, PageHeader `back`/`tabs`, `Link` `back`, and the `Text` component.
   Files: `design-system/{Tabs,PageHeader,Link,Text}.tsx` + `.module.css`, `index.ts`, `README.md`, `showcase/specimens.tsx`, `__tests__/*`.
2. Routing table with aliases and `#/automations/{rules,history,schedule}`.
   Files: new `routes.ts`, `App.tsx`, `screens/Automatizations.tsx` → rename `screens/Automations.tsx`.
3. Rules as one DataTable (both types), Toolbar filters, row Menu, enable confirmation, naming pass.
   Files: `screens/ReviewOrders.tsx` + `QAOrders.tsx` → new `screens/AutomationRules.tsx`, `ReviewPauseBanners.tsx`, `design-system/DataTable.tsx`, tests `ReviewOrders.test.tsx`, `OperatorWorkflows.test.tsx`.
4. Mount `ToastProvider`; replace success banners in Automations.
   Files: `main.tsx`, the screens above.

**Phase 2: Errors and freshness everywhere (M)**
5. `Error.detail` in the API, generated code, server wrapping of gc stderr.
   Files: `api/openapi.yaml`, `make generate` → `internal/apigen`, `internal/server/api.go` and handlers returning `err.Error()`, `web/src/api/schema.ts`.
6. `api/client.ts`, `Disclosure`, `Banner`/`Toast` `detail`, `ErrorBoundary`.
   Files: `design-system/{Disclosure,Banner,Toast,ErrorBoundary}.tsx`, every screen's fetch helper.
7. `useResource` on `/api/v1/events`, the `Freshness` component, removal of every Refresh button (§4.3).
   Files: new `api/resource.ts`, `api/events.ts`, `design-system/Freshness.tsx`, `api/reviewOrders.ts`, `api/qaOrders.ts`, `Agents.tsx`, `Health.tsx`, `Spend.tsx`, `FormulaUsage.tsx`, `Devices.tsx`. Coordinate the run screens with design-runs.md.

**Phase 3: Creation and detail flows (M)**
8. New automation Dialog with `RunTypeCard` automation variant; wizards in a Dialog with `Stepper`; Verify step using dry-run.
   Files: `design-system/{RunTypeCard,Stepper}.tsx`, `ReviewOrderEditor.tsx`, `QAOrderEditor.tsx`, `ManualReview.tsx` (becomes the "Review a change" Dialog).
9. Automation detail (Activity | Settings), "Run now", `lastActivityAt`/`lastOutcome`.
   Files: `api/openapi.yaml` (fields + `POST /review-orders/{name}/sweep`, `/qa-orders/{name}/sweep`), `internal/server`, `internal/mcpserver/server.go` (`sweep_review_order`, `sweep_qa_order`), `commands/review-sweep`, new `screens/AutomationDetail.tsx`, `ReviewHistory.tsx` (rule filter, DataTable pagination).

**Phase 4: Guzzoline (M)**
10. Spend | Formulas | Budgets | Prices tabs; stat strip; run spend page; Budgets and Prices edit Dialogs; run picker.
    Files: `screens/{Guzzoline,Spend,FormulaUsage,Budgets}.tsx`, new `screens/RunSpend.tsx`, `format.ts`, `Timestamp`.
11. (Later) Date range on `/api/v1/usage` + MCP `get_usage` + CLI `usage --since`.

**Phase 5: Health, Settings, Agents (S each)**
12. Health tabs; header Back up; Maintenance panels; Readiness from existing dependency data.
    Files: `screens/Health.tsx` split into `HealthStorage.tsx`/`HealthMaintenance.tsx`/`HealthReadiness.tsx`.
13. Settings tabs; LAN confirmation; Pair-a-device Dialog; Devices DataTable (retire `DeviceRow` into a row Menu or keep its dialog logic as a hook).
    Files: `NetworkSettings.tsx`, `Pairing.tsx`, `Devices.tsx`, `RunSettings.tsx`, `design-system/DeviceRow.tsx`.
14. Agents filters (Live / Needs attention / All), Last active and quiet flag, session detail header actions.
    Files: `screens/Agents.tsx`, `vocabulary.ts`.

**Phase 6: Polish and guards (S)**
15. Nav counts and sidebar footer (freshness, city·rig); tokens `--bf-tracking-label` and `--bf-backdrop`; breakpoint rule test; delete `DispatchRun.tsx`; retire `OrderCard`.
16. Extend `screens-lint`/`rules.test.ts`:
    - forbid `<p>`/`<div role="tabpanel">` in screens
    - forbid a Button labelled `/^Refresh/`
    - forbid `Link` as a `Banner` action

    These lock the grammar in.

---

## 6. Decisions for the owner

1. **"Automation" is the product term;** "watch" is removed and "order" is kept only for gc files, CLI and the Schedule tab.
2. **Enabling an automation confirms; disabling does not.**
3. **Settings has Preferences, not Appearance**, because the theme toggle stays single, in the shell.
4. **Schedule shows city maintenance orders**, hidden by default behind the Owner filter.
5. **Buttons may carry `href`** for navigation calls to action (empty states, banners). Inline and back links remain links.
