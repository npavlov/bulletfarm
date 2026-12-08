# Changed files viewer proposal

Scope: the **Changed files** tab of a run (`#/runs/<id>/changes`, see
`runs-redesign.md` §2). It fits under the run's `PageHeader`, the "Next" strip and the
run `Tabs`. The tab adds at most one `Banner`, a `FilterBar`, and a master-detail body: a
file navigator and a diff pane. Shared rules: tokens only, Night and Day, components from
`design-system/`, and links that only navigate.

Evidence: `screens/RunChanges.tsx`, `design-system/Diff.tsx` and `diffParse.ts`, the
`RunChanges` and `RunChange` schemas in `api/openapi.yaml`, `commands/changes/changes.rb`,
the live API for `expens-cnu`, and the earlier control center's git workspace (ideas only).

---

## 0. What is wrong today

- The tab shows a table of files where each path is a `Button`, plus one `Diff` below it.
  Every status pill uses the `idle` tone. The table gives no line counts. You can't move
  between files from the keyboard, and you can't mark a file as viewed. Selecting a file
  refetches the whole list, and the page scrolls away from the table.
- The URL carries no file or line, so you can't link to a finding.
- The API doesn't say which files are committed and which are only in the working tree.
  `changes.rb` computes a `tracked` flag and then drops it. In the live run,
  `questions.md` is committed and `design.md` is untracked, yet both just say "added".
  The draft PR/MR gets commits only, so this difference matters to the operator.
- The API returns no head commit, no totals and no per-file counts. `binary_paths` already
  runs `git diff --numstat` and throws the counts away.
- Without `?path=`, the API still returns `selected` as an object of empty strings
  (`{"path":"","status":""…}`). `selected` should be left out instead.
- During Implementing, the hands work in unit worktrees (`<run>/units/<unit>`, branch
  `bulletfarm/unit-<run>/<unit>`). The run worktree only shows their work after the
  integrator merges it. So a run with three busy hands shows "2 files", and nothing on
  the page explains why.

---

## 1. Layout

**Wide (content width of 64rem or more).** Two panes. The file navigator is on the left
(20rem, sticky under the tabs, and it scrolls inside itself). The diff pane fills the rest.
The page scrolls the diff, and the navigator stays in view.

**Medium and narrow (below 64rem).** List and detail take turns. With no file selected,
the navigator fills the width. Selecting a file opens the diff full width, with a sticky
**file switcher bar** on top: "← Files", "3 / 14", the file name and ‹ › buttons. On
phones the same bar also sits at the bottom, within thumb reach. "← Files" goes back to
the list at the same scroll position, because the selection lives in the URL and history
back works. Diffs scroll sideways inside themselves. The page never does.

### Wide wireframe

```
[< Runs]  Runs / Feature / claim-status-filter                       ● Live · 3 s ago
CLAIM-STATUS-FILTER                                          [~ Implementing]
Feature · Full · expens-cnu ⧉ · specs/claim-status-filter · main @ f0d67ba
 Progress │ Design & approval │ Changed files (14) │ Tokens │ Local build │ Terminal
┌ COMPARING ─────────────────────────────────────────────────────────────────────────────┐
│ f0d67ba ⧉ (pinned at dispatch) → run branch @ 9c41e07 + working tree                    │
│ 14 files · +412 −88 · 11 committed · 2 uncommitted · 1 untracked · 5 of 14 viewed       │
└────────────────────────────────────────────────────────────────────────────────────────┘
[! 3 files are not committed yet. The draft is built from commits only.      [Show them]]
[⌕ Filter files…      ] [Status: Any ▾] [Group: Folder|Flat|Unit] [ ] Hide viewed  12 of 14
┌ FILES ──────────────────────┐┌ src/claims/handler.go ─────────────────────────────────┐
│ ▾ specs/claim-status-filter/ ││ [M] src/claims/handler.go  +38 −6  committed           │
│   [A] design.md   +120  ●u   ││ [⧉ Copy path] [Unified|Split] [ ] Wrap  [x] Viewed (v) │
│   [A] questions.md +23   ✓   │├────────────────────────────────────────────────────────┤
│ ▾ src/claims/          +96 −12││ @@ -40,9 +40,21 @@ func listOwnClaims(…)             │
│ ▸ [M] handler.go   +38 −6  ◀ ││  40  40   q := r.URL.Query()                           │
│   [M] service.go   +21 −4  ✓ ││  41     − limit := parseLimit(q.Get("limit"))          │
│   [A] filter.go    +37       ││      41 + limit, err := parseLimit(q.Get("limit"))     │
│   [R] store.go ← repo.go +0 −2│      42 + status := q.Get("status")                    │
│ ▾ api/                        ││ ···  12 unchanged lines  [Expand ↑] [Expand ↓] ···     │
│   [M] openapi.yaml +40 −3    ││ @@ -77,4 +89,12 @@                                     │
│ ▸ web/ (4 files)   +88 −61   ││  …                                                     │
│ ▸ Generated (1)    +1.2k −940││                                                        │
│   [B] logo.png  binary       ││ [‹ Previous file]  change 1 of 3 (n/p)  [Next file ›]  │
└──────────────────────────────┘└────────────────────────────────────────────────────────┘
 j/k file · n/p change · v viewed · ] next unviewed · / filter · ? shortcuts
```

`●u` is an uncommitted or untracked marker with a word for assistive technology. `✓`
means viewed. `◀` marks the selected file. The letters are status marks:
A added, M modified, D deleted, R renamed, B binary.

### Narrow wireframes (400 px)

```
┌ CHANGED FILES (14) ──────────────┐   ┌──────────────────────────────────┐
│ f0d67ba → 9c41e07 + working tree │   │ [← Files]  3/14 handler.go [‹][›]│
│ +412 −88 · 3 not committed       │   │ [M] src/claims/handler.go +38 −6 │
│ [⌕ Filter files…              ]  │   │ [⧉] [ ] Wrap  [x] Viewed         │
│ [Group: Folder ▾] [ ] Hide viewed│   ├──────────────────────────────────┤
│ ▾ src/claims/        +96 −12     │   │ @@ -40,9 +40,21 @@               │
│   [M] handler.go  +38 −6         │   │ 40 40   q := r.URL.Query()       │
│   [M] service.go  +21 −4  ✓      │   │ 41    − limit := parseLimit(q.…▸ │
│   [A] filter.go   +37            │   │    41 + limit, err := parseLim…▸ │
│ ▸ web/ (4)        +88 −61        │   │ (scrolls sideways inside itself) │
│ …                                │   ├──────────────────────────────────┤
│                                  │   │ [‹ Prev]  change 1/3  [Next ›]   │
└──────────────────────────────────┘   └──────────────────────────────────┘
        list (no file selected)                 file selected
```

On narrow screens, split view is turned off, and wrap is on by default.

---

## 2. File navigator

- **Grouping.** A `SegmentedControl` offers Folder, Flat and Unit.
  - **Folder** is the default. Directories with a single child are compressed into one
    row (`src/claims/`). Each folder row shows a file count and the summed +/−, and it
    collapses.
  - **Flat** sorts by path.
  - **Unit** groups files by the unit that changed them, with a "Not attributed" group
    for the rest. It appears only when the API returns attribution (later).
- **Pinned groups.** In feature runs, the run's spec folder comes first, because
  `design.md` and `questions.md` are read differently from code. Generated files go last,
  in a collapsed "Generated" group.
- **A row** shows the status mark, the file name (folder mode) or path (flat mode), the
  +/− counts in the data face, an uncommitted or untracked marker, and a viewed check.
  A rename reads "store.go ← repo.go". A binary file says "binary" in place of counts.
  The full path is in a `Tooltip` and in the accessible name.
- **Filtering** uses the shared `FilterBar`:
  - The search field matches the path; a glob (`*.go`, `web/**`) is allowed.
  - Status is a `Select` with Any, Added, Modified, Deleted, Renamed, Binary and Not
    committed.
  - "Hide viewed" is a `Checkbox`.
  - The summary reads "12 of 14 files", with **Clear filters**.
  - Filters go in the hash query and are not stored, so each run opens unfiltered.
- **Viewed** is stored per device in `localStorage` under
  `bulletfarm.changes-viewed.<runId>`, as a map from path to a short hash of the patch
  seen. If the patch changes later, the file shows "changed since viewed" and its check
  clears. The store keeps the 50 most recent runs. This is derived, per-device UI state,
  not run state, so it does not belong in SQLite or beads.
- **Selection** is single. The selected row has `aria-selected` and a brass edge.

---

## 3. Diff pane

- **Header.** The status mark, then the path in the data face (old → new for a rename),
  then +/− counts and the scope ("committed", "uncommitted" or "untracked"). After that
  come **Copy path** (`IconButton`), the **Unified | Split** `SegmentedControl` (wide
  only), the **Wrap** `Switch` and the **Viewed** `Checkbox`. View mode and wrap are
  stored per device (`bulletfarm.diff-view`, `bulletfarm.diff-wrap`).
- **Line numbers** stay in two gutters. They can't be selected, and they are not copied.
  Clicking a number sets the deep link and highlights the line. Shift-click selects a
  range.
- **Word-level highlight.** Within a hunk, pair each run of removed lines with the added
  run that follows it, and diff them by token (words and punctuation, LCS) on the client.
  Changed spans get `<del>`/`<ins>` with a stronger tint and an underline in the same hue,
  so colour is not the only cue. Skip it for line pairs over 500 characters, or when
  fewer than 30 % of the tokens match. A full rewrite would only add noise.
- **Split view** is built from the same parsed hunks: removed lines go left, added lines
  right, aligned in order, with blank filler cells. It needs a pane at least 64rem wide;
  below that the control is hidden and unified is used.
- **Context expansion.** Between hunks, and at the start and end of the file, a row reads
  "··· 12 unchanged lines" with **Expand ↑** and **Expand ↓** (20 lines each) and
  **Expand all**. Phase 1 has no data for this, so the row shows only the count. Phase 2
  refetches the file once with `context=all` and reveals lines from it locally.
- **Large files.** The current `Diff` starts collapsed above 400 lines; keep that. When
  open, render the first 2,000 lines, then **Show the remaining 6,412 lines**. When the
  server truncates (above 1 MiB), a `Banner tone="idle"` says so and shows the worktree
  path to open the file locally.
- **Binary files.** "Binary file, 48 KB → 51 KB" once sizes exist. For images, a
  side-by-side preview comes later; it needs a content endpoint.
- **Generated and lock files** start collapsed with the reason, for example "Generated
  (declared in .gitattributes) · +1,204 −940 · [Show diff]". To stay stack-agnostic, the
  classifier uses only what the rig declares: `linguist-generated` or `-diff` in its
  `.gitattributes`, and `generated` globs in the project profile (editable by a person).
  The panel adds one neutral rule: files whose first lines say "generated" and "do not
  edit". It keeps no built-in list of lock file names.
- **Markdown** files (`design.md`) get a **Diff | Rendered** toggle later. Rendered uses
  `Markdown` on the new content and needs the full-content endpoint.
- **Change navigation.** The diff footer reads "change 1 of 3" with ‹ ›. `n` and `p` move
  between hunks. Past the last hunk, `n` moves to the next file's first hunk.

---

## 4. Keyboard

The shortcuts are active only while focus is inside the tab and outside a text field.
Each control lists its keys in `aria-keyshortcuts`.

| Key | Action |
|---|---|
| `j` / `k` | Next or previous file in the visible order (filters applied, collapsed folders skipped) |
| `n` / `p` | Next or previous change (hunk); moves across files at the ends |
| `]` / `[` | Next or previous unviewed file |
| `v` | Toggle viewed. `Shift+v` marks the file viewed and goes to the next unviewed file. |
| `Enter` / `o` | Open the focused file (narrow: show its diff) |
| `Esc` | Return focus to the navigator (narrow: back to the list) |
| `/` | Focus the file filter |
| `w`, `s` | Toggle wrap, toggle split |
| `c` | Copy the path of the selected file (Toast "Path copied") |
| `?` | Shortcuts `Dialog` |

The navigator uses roving tabindex (`role="tree"` in folder mode, `role="listbox"` in
flat mode). Arrow keys move, and Left and Right collapse and expand folders, following
the ARIA tree pattern.

---

## 5. Header, deep links and states

**Comparing line.** This is a compact `KeyValue` row in a plain `Panel`:
- the base, with a `Mono` short sha and copy, labelled "pinned at dispatch" (feature) or
  "tested revision" (QA);
- the head (phase 2);
- the totals (phase 2);
- the scope counts (phase 2);
- the viewed progress.

The worktree path moves into a `Tooltip` on the base, plus a footer `KeyValue`; it is
not part of the main line. **No Refresh button.** The list refetches when the tab opens,
when the run's `updatedAt` changes through `/api/v1/events`, and when the window regains
focus. A refetch keeps the selection and the scroll position.

**Banner, one at a time, in this priority:**
1. A read error that still has data: "Showing changes read at 12:41. Retry" (`bad`).
2. A deep-linked file that is not changed: "specs/x.md is no longer changed in this run"
   (`idle`; the first file is selected instead).
3. Uncommitted or untracked files: "3 files are not committed yet. The draft is built
   from commits only." (`idle`, with **Show them**, which sets the status filter).
4. Implementing, while units are not yet merged: "2 units are still working in their own
   worktrees. Their changes appear here after integration." (`wait`, with a link to
   Progress).

**Deep links.** `#/runs/<id>/changes?file=src%2Fclaims%2Fhandler.go&line=R42-R50&view=split`.
`R` is the new side and `L` the old side. Selecting a file pushes a history entry.
Selecting a line replaces the current entry. The highlighted line scrolls into view
under the sticky header. **Copy link to line** sits in the line-number context menu (a
`Menu` on the gutter's focus). Review findings and QA evidence can use the same format.

**States.**

| State | Shows |
|---|---|
| Loading list | `Skeleton variant="table" rows={8}` in the navigator. The diff pane is empty. |
| Loading patch | The previous diff stays, dimmed, with an inline `Loader` in its header. The next and previous files are prefetched, so this is rare. |
| `ready`, nothing selected (wide) | The first unviewed file is selected automatically. |
| `empty` | `EmptyState` "No changes yet". Its text depends on the phase: "The Architect has not committed anything" or "The worktree matches f0d67ba". |
| `worktree_unavailable` | `EmptyState` "Worktree not on this host", explaining that the run's checkout is missing or not owned, and that nothing is created by reading. |
| `baseline_unavailable` | `EmptyState` "No recorded baseline": this legacy run never pinned its start, so no comparison is guessed. |
| Patch 400 | The banner from item 2 above. |
| Error, no data | `EmptyState` "Changed files could not be read" with **Retry**. |
| Filtered empty | "No files match these filters" with **Clear filters**. |

---

## 6. API needs

For every item: the contract goes in `api/openapi.yaml` first, then `make generate`.
CLI `changes` and MCP `get_run_changes` show the same data, which keeps feature parity.

| Need | Where | When |
|---|---|---|
| Leave `selected` out when no `path` is asked for (today it is an object of empty strings) | `changes.rb` and a pointer in the generated type | now |
| `added` and `removed` per file (from the numstat already computed; untracked files counted from their patch); `null` for binary | `RunChange` | now |
| `scope` per file: `committed`, `uncommitted` (tracked, differs from HEAD; may also have commits) or `untracked` | `RunChange` | now |
| `headCommit`, `branch`, `totals {files, added, removed}` | `RunChanges` | now |
| `context` query (`3`…`500` or `all`) passed to `git diff -U` | `getRunChanges`, MCP param, CLI `--context` | now |
| Patch size cap (1 MiB) with `truncated: true` and `lines` | `RunChange` | now |
| `fingerprint` (hash of HEAD, index and status), so the client can drop stale patches and the viewed state can follow the server | `RunChanges` | later |
| `generated: {reason}` from `git check-attr` and profile globs | `RunChange`, profile schema | later |
| `commits[]` (sha, subject, unit) for base..HEAD, per-file `units[]`, and `?commit=` / `?unit=` to scope the list and patch | `RunChanges`, pack command reading unit beads | later |
| Unit worktree sources before integration: `?source=unit:<unit>` compares a unit branch with its fork point | pack command, `lib/worktree.sh` paths | later |
| File content at a revision (`?path&content=old\|new`) for rendered Markdown, image previews and binary sizes | new read | later |
| Batch patches for an "all files in one scroll" mode | new read | later |
| A `run.changes` event when the worktree changes | `/api/v1/events` | later |

---

## 7. Design-system changes

Prefer variants; tokens only; check every change in Night and Day. Each change gets
showcase specimens, tests with axe, and a README inventory row.

| Change | Kind | Sketch |
|---|---|---|
| `Diff` header actions | variant | `actions?: ReactNode` slot for copy, view, wrap and viewed; `scope?: "committed" \| "uncommitted" \| "untracked"` shown as a word |
| `Diff` view and wrap | variant | `view?: "unified" \| "split"`; `wrap?: boolean`; `wordDiff?: boolean` (default on) |
| `Diff` navigation | variant | an imperative handle `{ nextChange(), previousChange(), count }`; `targetLines?: {side, from, to}`; `onLineSelect?` |
| `Diff` gaps and limits | variant | `expandable?: { onExpand(gap, direction) }` and gap rows; `collapsedReason?: "large" \| "generated" \| "viewed"`; `renderLimit` (2,000) with "Show remaining" |
| `ChangeTree` | new product piece (beside `PlanView`) | `{ files: {id, path, oldPath?, status, binary, added?, removed?, scope?, viewed, changedSinceViewed, generated?, unit?}[]; groupBy: "folder" \| "flat" \| "unit"; pinned?: {label, prefix}; selectedId; onSelect; onToggleViewed; label }`. Tree and listbox roles, roving focus, compressed folders, folder totals. This is navigation, not a growing resource list, so it is not a `DataTable`. **Owner to confirm** against "lists that grow are tables". |
| `Pill` letter form | variant | `form?: "word" \| "letter"`: a one-letter mark (A, M, D, R, B) with the word as its accessible name and in a `Tooltip`; tones: added ok, deleted bad, modified, renamed and binary idle |
| `Checkbox` hidden label | variant | `labelHidden` for the per-row viewed check (it keeps an accessible name) |
| `Mono` key | variant | `variant="key"` for shortcut hints and the shortcuts dialog |
| Tokens | tokens | `--bf-diff-add-word`, `--bf-diff-del-word` (stronger tints) and `--bf-diff-target` (deep-linked line), each with Night and Day values. Add text-on-tint pairs (4.5:1) to `tokens.test.ts`. |
| `PixelIcon` | assets | `folder`, `file`, `link`, `wrap`, `split`, plus `chevron-left` and `chevron-right` (already planned), drawn in `brand/generate.py` |

The master-detail grid and the sticky navigator are screen layout, built with the space
tokens.

---

## 8. Phased plan

**Phase 1: navigator and keyboard (M, no API change).**
- Add `ChangeTree`, the `Pill` letter form, the `Diff` actions slot, wrap, hunk
  navigation and target lines, and the icons.
- Rewrite the screen. Selection goes in the URL. Prefetch the neighbouring files, so
  selecting a file no longer refetches the list. Add viewed in `localStorage`, the
  keyboard map, the narrow switcher bar and the states table. Remove the Refresh button.
- Files: `design-system/ChangeTree.tsx` and `.module.css`, `Diff.tsx` and
  `.module.css`, `Pill.tsx` and `.module.css`, `Checkbox.tsx`, `Mono.tsx`, `index.ts`,
  `README.md`, `showcase/specimens*.tsx`, `__tests__/`, `brand/generate.py`, `brand.ts`;
  `screens/RunChanges.tsx`, `screens/changesView.ts` (new: grouping, filter, viewed
  store, keys), `screens/RunChanges.test.tsx`.
- Coordinate with the run-detail work on `App.tsx` (query parsing) and
  `runPreferences.ts` (diff preferences).

**Phase 2: counts, scope and context (S–M, API).**
- Make the §6 "now" rows. The UI then shows counts, totals, the comparing line, the
  uncommitted banner and context expansion.
- Files: `commands/changes/changes.rb`, `run.sh`, `help.md`,
  `tests/commands/changes_test.sh`, `api/openapi.yaml`, `internal/apigen` (generated),
  `internal/livestate/run_changes.go` and its test, `internal/mcpserver/server.go`
  (`context`), `screens/RunChanges.tsx`.

**Phase 3: review comfort (M, UI only).**
- Split view, word-level highlight, the render limit and truncation, line deep links with
  ranges, the shortcuts `Dialog`, the new tokens and their contrast tests, and the
  neutral generated-file rule.
- Files: `design-system/Diff.tsx`, `diffParse.ts` (pairing and the word diff, or a new
  `diffWords.ts`), `tokens.css`, `tokens.test.ts`, `screens/RunChanges.tsx`.

**Phase 4: attribution and live (L, API).**
- Add commits and units, group by unit, unit-worktree sources before integration and the
  implementing banner. Add the fingerprint and the `run.changes` event, generated files
  from attributes and the profile, and the content endpoint for rendered Markdown and
  images.
- Files: the pack command and `lib/worktree.sh` helpers, the profile reader,
  `api/openapi.yaml`, livestate, the events stream, MCP, the CLI, `ChangeTree`
  `groupBy="unit"`.
