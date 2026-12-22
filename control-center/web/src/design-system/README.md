# Bullet Farm design system

The control center is built from this directory and nothing else. A screen is
an arrangement of these components; it never styles its own.

Brand source: `brand/BRAND.md`. Tokens: `./tokens.css`.

Live reference with previews of the components and a whole screen:
https://claude.ai/artifact/488FMkr7ofM9gxpevmfLkY (private to the owner until shared).

## The rules

1. **Every visible element comes from here.** A screen imports components from
   `design-system/`; it does not write a `<button>`, `<input>`, `<select>`,
   `<table>`, `<dialog>` or a status label by hand.
2. **Reuse first.** Before adding anything, check the inventory below: an
   existing component, an existing variant, or two existing components composed.
3. **Something missing? Add it here, then use it.** A new element is added to
   the design system in the same change — component, its states, an entry in
   this file — and the screen consumes it. Never a one-off inside a screen.
4. **A new variant beats a new component.** If the element is an existing one
   in a different size, tone or density, add a variant.
5. **Only tokens.** No raw hex, `rgb()`, pixel font sizes, ad-hoc spacing or
   font names outside `tokens.css`. Components use the semantic `--bf-*`
   tokens, never `--bf-raw-*`.
6. **Screens own layout only.** A screen may set grid, flex, gap and width
   using the space tokens. Colour, type, borders, shadows and states belong to
   components.
7. **No style overrides from outside.** No `className` or `style` reaching into
   a component to restyle it. If a component cannot do what a screen needs, the
   component changes (rule 3 or 4).
8. **State is never colour alone.** Every state carries a word or an icon as
   well as its colour.
9. **One file per component**, named for what it is (`Button.tsx`), exported
   from `index.ts`. Screens import from the index.

## Look

- **Pixels.** Square corners, 2 px borders, hard offset shadows without blur.
  Pixel art (logo, icons) is shown at whole-number scale with
  `image-rendering: pixelated`.
- **Two themes: Night and Day.** Night (dark) is the default; on first open the
  app follows the system setting, after that the person's choice is remembered.
  `ThemeToggle`, with the section navigation (at the foot of the sidebar on
  wide screens, in the top bar on phones), switches them by setting
  `data-theme` on the root element. Every semantic colour token has a value in both themes, so a
  component written with tokens needs no theme-specific code — and must not
  have any. Check every new component in both.
- **Brass is the only accent.** Sprout, brass-as-waiting and rust mean state.
  Brass as text is `--bf-accent-text`, which darkens in Day to stay readable.
- **Three faces.** Display (Press Start 2P) for the product name, page titles
  and short labels of 20 characters or fewer. Text (IBM Plex Sans) for
  everything read. Data (IBM Plex Mono, tabular numerals) for ids, token
  counts, costs, durations, logs and code.
- **Works on a phone.** The panel is opened from other devices: every screen
  works at 400 px wide, controls that can be tapped are at least 44 px tall
  there, and only tables, diffs and logs scroll sideways, inside themselves.
- **Motion is short and stepped.** Respect `prefers-reduced-motion`.

## State vocabulary

One vocabulary for runs, units, gates, reviews, orders and devices.

| Tone | Token | Means | Words |
|---|---|---|---|
| ok | `--bf-ok` | finished well | harvested, passed, merged, enabled, paired |
| wait | `--bf-wait` | in motion or needs a person | running, planning, awaiting approval |
| bad | `--bf-bad` / `--bf-bad-text` | went wrong | failed, gate failed, over budget, aborted |
| idle | `--bf-idle` | nothing happening | queued, disabled, skipped, report-only |

## Inventory

Status: **planned** until the component exists in this directory, **done**
once it is here with its states, tests and a place in the showcase. Update the
row when it lands or changes.

### Actions

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Button` | tone: primary, secondary, danger, ghost · size: sm, md, lg · loading, disabled · `href` | One primary per view. Danger asks for confirmation through `ConfirmDialog`. With `href` it is a call to action that navigates ("Open", "Review design", "Open draft"): a link with the button's look; external URLs open a new tab, show ↗ and say so; disabled or loading it renders as a disabled button. | done |
| `IconButton` | same tones and sizes | Requires an accessible label. Icons come from `PixelIcon`. | done |
| `Link` | inline, standalone | External links (explicit, or an absolute http(s) URL on another origin) open a new tab, show the host and say so. `javascript:`, `vbscript:` and `data:` URLs are refused and shown as text. Standalone is a full tap target on phones. | done |
| `Menu` | trigger size sm, md, lg · tone ghost, secondary | Actions behind a "more" button. Arrows, Home and End move and skip disabled items; Escape and Tab close; choosing returns focus to the button. A danger item's label says what it destroys. | done |

### Input

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Field` | kind: control, group | Label, hint and error around any control. Every control sits in one. `TextField` and `Select` bring their own. | done |
| `TextField` | text, number, search, date, multiline | `date` picks a UTC day (YYYY-MM-DD) in the data face, bounded by `min` and `max`: a spend range's From and To. | done |
| `Select` | — | | done |
| `Checkbox` | — | | done |
| `Switch` | — | For on/off that applies at once: enable a review order, auto mode. | done |
| `SegmentedControl` | — | Two to four exclusive choices: manual / automatic, GitHub / GitLab. | done |
| `ThemeToggle` | — | Night / Day. One instance, in the `AppShell` with the section navigation: the foot of the sidebar on wide screens, the top bar on phones. | done |
| `TagInput` | data face · validate | Lists in filters: authors, labels, path globs. Enter or a comma adds, Backspace on an empty input removes the last, a pasted list is split, text left on blur is added. Adds and removes are announced; a refused tag's message is the field error. | done |

### Status and data

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Pill` | tone: ok, wait, bad, idle · form: word, letter | The state vocabulary above. Always has a word. The letter form is a one-letter mark (A, M, D, R, B for a changed file) whose word is its accessible name and hover text. | done |
| `Count` | — | A small number on a tab or row. | done |
| `Stat` | — | One big figure with a label and unit. | done |
| `Meter` | tone follows value | Budget used against its limit: within budget, close to limit from 80 %, over budget at 100 %. | done |
| `SegmentBar` | — | A run's units as coloured segments plus a visible text summary. Idle segments have at least 3:1 contrast against the run card and panel backgrounds in both themes. | done |
| `DataTable` | density: regular, compact · sortable columns · column `hideBelow: "narrow"` or `"medium"`, `align`, `wrap: true` or `"narrow"` · controlled `sort` · `toolbar` · `loading` · `emptyAction` · `rowHref` | Numeric columns right-aligned in the data face. Scrolls inside itself, fading (`--bf-scroll-fade`) the edge that has more columns beyond it, except while focused, when the focus ring shows; sort controls have 44 px touch targets. `toolbar` sits above it (normally a `FilterBar`); `loading` shows a table `Skeleton`; `emptyAction` puts one action (Clear filters) beside the empty text; `rowHref` makes a click anywhere on the row outside its controls open it, while the row's title `Link` stays the keyboard target; `hideBelow` drops a column below 40rem (`"narrow"`) or up to 64rem (`"medium"`, the least needed column of a wide table); `wrap` marks a prose column (a message, a suggested fix) that wraps between `--bf-column-sm` and `--bf-measure` wide, so long text shares the width instead of pushing later columns off-screen; `wrap: "narrow"` is for a name or a short phrase in a table with many columns: it wraps down to `--bf-column-xs` and stays centred in its row. | done |
| `Stepper` | density: regular, compact · states: done, current, waiting (needs you), blocked, failed, pending, skipped | A run's lifecycle stages from `RunDetail.stages` (regular, on Progress) or `Run.stages` (compact, in the Runs list's Stage column), as an ordered list with `aria-current` on the stage the run is at. Every state has a word and a glyph or cell shape (filled, outlined, blinking pip, dashed) as well as its colour. Regular shows each stage with its state word and detail ("revision 2", "3/5 units") and stacks below `40rem`; compact is one cell per stage plus the current stage in words ("Implement 3/5 units"), for table rows: the cells keep their width, so a table column is never narrower than them, and the words wrap below instead of being cut, with each stage's words hidden for assistive technology. | done |
| `KeyValue` | — | Label and value pairs: run details. | done |
| `Chart` | kind: bar, stacked, line · height: sm, md, lg | Token spend over time, by role, by model. At most four series, coloured `--bf-chart-1…4` and distinguished by fill patterns, line dashes and marker shapes repeated in the legend; drawn at its real width; a hidden table carries the data. | done |
| `Mono` | inline, block | Ids, paths, commands. Block has a copy button and scrolls inside itself. | done |
| `Diff` | status: added, modified, deleted, renamed · binary · collapsed · scope · actions · wrap · target lines · expandable gaps | One file's changes. Path, status `Pill`, counts read out as "12 added, 3 removed" (or given by the server), the scope as a word (committed, uncommitted, untracked) and an `actions` slot for copy, wrap and viewed. The sign column carries the meaning, `--bf-diff-add`/`--bf-diff-del` repeat it. `wrap` breaks long lines instead of scrolling sideways. `targetLines` tints a deep-linked range with `--bf-diff-target`, an accent edge and a hidden "linked line", and scrolls it into view; with `onLineSelect` the line numbers are pointer targets (Shift extends). Gaps of unchanged lines show their count; with `onRequestContext` they offer Expand up, Expand down (20 lines) and Expand all, revealed locally from one full-context `contextPatch`. A ref (`DiffHandle`) steps between changes for n and p. Starts collapsed above 400 lines. Scrolls inside itself. Split view and word-level highlight (`--bf-diff-add-word`/`--bf-diff-del-word`, styled on `ins`/`del`) come later. | done |
| `LogView` | line numbers, wrap, streaming, live | Streaming text in a sunken well. Follows new lines while the reader is at the bottom, else offers "Jump to latest". Line numbers are not copied. Error lines carry a hidden "error:" word as well as colour; "0 errors" is not one. Silent to screen readers unless `live`. | done |
| `TerminalView` | connecting, attached, watching, ended, disconnected · read-only · failed to start | A program worked by hand (the run's tmux session): xterm.js in a well of `--bf-terminal-height`, coloured from the `--bf-terminal-*` tokens, which stay dark in both themes because the programs in it choose colours for a dark ground. The screen writes output through its handle and receives keystrokes as UTF-8 bytes and its size in cells. The bar under it shows the connection as a `Pill` with a word, a detail (the session name) and actions such as Reconnect. `readOnly` is for a program somebody else works in (an agent's console): the screen passes whole pictures to `show`, the view keeps the program's own size and scrolls sideways when that is wider than the well, and no keystroke, paste or mouse event leaves it; `ended` keeps the last picture. xterm.js loads on first use. | done |
| `Markdown` | `headingOffset` · `toc` · `collapsible` · `renderCode` | A spec, a design and the plan written into it. Parsed into React elements, never set as HTML: raw HTML stays text, links go through `Link`. Headings (sized by their rank in the document, so a shifted document keeps its hierarchy; each has an anchor id), lists, task lists, code fences (`Mono` block with copy), tables, quotes, rules; prose held to `--bf-measure`. `toc`: contents built from the headings, beside the document and sticky from 64rem, above it and closed on narrower screens; entries move focus to the heading without touching the hash route. `collapsible`: long sections get a Collapse button (they start expanded; a contents entry reopens one). `renderCode`: a fence of a known language rendered as something else, such as a plan as `PlanView`. | done |

### Structure

| Component | Variants | Notes | Status |
|---|---|---|---|
| `AppShell` | — · `focusKey` · `context` | Brand, native-link route navigation and content area. `context` names where the panel works (the attached city, the served rig) under the name as label and value pairs in the data face; a value with `href` is a `Link` to where it is explained or changed. The workspace layout uses a desktop sidebar and a compact top bar on phones. When `focusKey` (the route's path) changes, focus moves to the content, except while it is on a tab list (arrow keys keep moving through route tabs) or in a dialog. | done |
| `Tabs` | navigation (real links), primary, secondary · overflow: wrap, scroll | Navigation marks the current page; primary and secondary tabs associate with their tabpanel and use a roving tab stop: arrow keys, Home and End move focus and selection, and focus stays on the tab list even when the tab changes the route. Optional leading icons identify workspaces. A tab's `count` (a `Count`) carries `countLabel`, read out after the number ("2 runs need you"). `scroll` keeps many tabs on one line, scrolls the selected one into view and fades (`--bf-scroll-fade`) an edge with more tabs beyond it, so a cut-off tab reads as more to scroll to. `TabPanel` is the view a tab shows, paired through `panelId`. | done |
| `Panel` | plain, titled | The one container. No nested panels. | done |
| `Stack`, `Row`, `Grid` | gap from space tokens | Layout primitives screens are allowed to use. | done |
| `PageHeader` | page · resource: `back`, `breadcrumb`, `status`, `meta`, `titleFace` text, `freshness` | Title in the display face, actions on the right. A resource page adds a ghost "← Runs" back button (named "Back to Runs"), a breadcrumb trail with the current page marked, a state `Pill` after the title, a muted meta line, a text-face title for long names, and the page's `Freshness`. | done |
| `Text` | body, muted, small · as p, span, div | Prose in the text face: paragraphs, muted explanations, meta lines. Screens never write a raw `<p>`. | done |
| `FilterBar` | search · filter controls · summary · Clear filters | Narrows the table under it. The controls take the free width and stay on one row while they fit, the search box growing to `--bf-column-lg` at most, then wrap; the result count ("12 of 37 runs") is announced politely; Clear filters shows only while a filter is set. | done |
| `Divider` | — | | done |
| `EmptyState` | — | Says what will appear here and offers the first action. | done |
| `Disclosure` | variant: box, inline · `defaultOpen` | Secondary detail behind a summary line on a native `details` element, announced as expanded or collapsed without script. `box`: a bordered section in a page or panel (raw plan JSON, returned findings, what was not needed). `inline`: an underlined line that takes its colour from where it sits, for detail inside a `Banner`, `Toast` or form ("Technical details" under an error, a wizard's limits, the CLI equivalent). Never hides what a decision depends on. | done |

### Feedback and overlays

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Dialog` | dismissible · size: md, lg | Closing it (or a screen removing it while open) returns focus to the control that opened it. Escape, backdrop and Close can be locked while an action cannot be interrupted safely. `lg` for long forms such as the clarifying questions. A dialog whose primary button states the consequence is the confirmation; do not stack a `ConfirmDialog` on it. | done |
| `ConfirmDialog` | regular, danger | Names the thing and the consequence; loading locks dismissal. | done |
| `Toast` | tone: ok, bad, idle · `detail` | Says what happened. Shown through `ToastProvider` and `useToast()`; failures stay until dismissed. `show(tone, message, { detail })` adds a collapsed "Technical details" under the message. | done |
| `Banner` | tone: wait, bad, idle · density: regular, compact · focusOnChange · next step: `title`, `meta` · `detail` | Persistent conditions; submission errors can receive focus and scroll into view when their message appears or changes. Regular is a filled strip. Compact is one quiet line on `--bf-surface` with the tone only on its word, and `meta` follows the message on the same line, wrapping under it when narrow. A compact banner with `title="Next"` (or "Failed") is a run's Next line: what happens or what failed, who advances it, at most one action, and a time only when a person is waited on or a step failed. The message is one sentence; `detail` goes under a collapsed inline `Disclosure` on a row of its own: a string (gc's output) as a `Mono` block, anything else as given (a failed gate's `LogView` with its retry and skip actions); `detailLabel` names it (default "Technical details"). | done |
| `Tooltip` | placement: top, bottom | Never the only place information lives. Describes its trigger through aria-describedby; shows on hover after a delay and on focus at once; Escape, blur and leaving hide it. | done |
| `Loader` | inline, block | Pixel animation, stepped. | done |
| `Skeleton` | line, card, table | For lists that load. A busy status named by its label; the shapes are hidden from screen readers and pulse in steps, still under reduced motion. | done |
| `Timestamp` | — | A moment as relative words ("4 min ago") in a `<time>`, with the absolute time in a `Tooltip`. Focusable so the absolute time can be read from the keyboard. | done |
| `Freshness` | live, refreshing, stale, offline · refresh | How fresh a page's data is ("Live · updated 14:02:31", "Refreshing · updated 14:02:31", "Stale since 14:01"), with the page's one "Refresh now". Sits in the `PageHeader`; stale data stays on screen. | done |
| `ErrorBoundary` | — | Contains a view that crashed while rendering: an `EmptyState` "View failed" with "Reload view" and the error under Technical details, while the shell keeps working. Wrap each tab panel; `resetKey` retries when the tab changes. | done |

### Brand and product pieces

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Logo` | mark, lockup, favicon | From `brand/`, parsed from the generated SVGs. The lockup's first word takes `--bf-text`, which reproduces both brand lockups. Never redrawn in a screen. | done |
| `PixelIcon` | size: sm, md, lg | Named icons from `brand/` (track icons and interface icons). The legacy `witness` asset key has the generated accessible name Code Review. Colour from tokens. New icons are drawn on the 8 px grid in `brand/generate.py`. | done |
| `RunCard` | — | One run in a list: type, title, id, source, crew, tokens, progress in words, current step, waiting owner, advance guidance, `Pill`, `SegmentBar`. Empty next-action fields are left out, never shown blank. The runs list now uses `DataTable`; kept for the showcase screen. | done |
| `RunTypeCard` | feature, AI Manual QA, Code Review · selected, disabled · `trigger` | An illustrated run-type choice with its purpose and result. Native button keyboard behavior; selection uses `aria-pressed` and a visible word. With `trigger` it is an automation choice (New automation): what starts it, then its result. | done |
| `PlanView` | hands, single agent, running, empty · heading: shown, none | The architect's plan: crew ("Architect + 3 hands" or "1 hand, whole spec"), budget, units in order with specialist, Tester, writable surface, dependencies, acceptance and security criteria and state, and what was not needed and why. `heading="none"` leaves out its own "Plan" heading where a heading around it already names the plan (a design's Work plan section); the section keeps the name Plan. | done |
| `DesignDecision` | open questions, none · review, returned findings · revision · plan, plan problem · approved | What a person reads before approving a design: the design's open questions first, called out in the waiting tone with their count, then what changes, the independent review (verdict `Pill`, which revision it covers, summary, findings returned behind a `Disclosure`), the revision's own account of what changed, and the plan as a `summary` `PlanView`. Markdown parts go through `Markdown`. `approved`: the open questions stay as a record ("approved with this question open") instead of asking to read them before approving. | done |
| `ChangeTree` | groupBy: folder, flat · pinned group · selected, viewed, changed since viewed, not committed | A run's changed files for moving between diffs: navigation, not a growing resource list, so not a `DataTable` (the owner accepted this exception). Folder mode is an ARIA tree of compressed folders (`src/claims/`) with file counts and summed +/−, the pinned group (a run's spec folder) first; flat mode is a listbox of paths. A row: status `Pill` letter, name ("store.go ← repo.go" for a rename), counts or "binary", a dot for not committed, a check for viewed, ↻ for changed since viewed; the full path and all of it are the accessible name. Roving focus: arrows move, Left and Right fold and climb, Home and End, Enter, Space or o opens; the selected file has `aria-selected` and a brass edge, and its folders open. `orderChangeFiles` gives the same order for next and previous file. | done |
| `PairDevice` | live, last minute, expired, renewing | The QR code (matrix from the server, drawn `--bf-qr-dark` on `--bf-qr-light` with a quiet zone in both themes), the link with copy, the one-time code grouped for typing, and a countdown. Expired: a message and "New code". | done |

## Working on it

From `control-center/web/`:

```bash
pnpm install
pnpm dev          # the showcase at http://localhost:5173/#/showcase
pnpm test         # render, keyboard and axe checks per component, token contrast, the rules above
pnpm typecheck && pnpm lint && pnpm build   # build writes dist/, which the Go service embeds
```

`#/showcase` renders every component in a Night and a Day scope side by side;
`#/showcase/screen` is a whole screen composed from the components.

- **Styles** live in one CSS module per component (`Button.module.css`), next to
  its `.tsx`. States are styled from attributes (`data-tone`, `aria-checked`),
  so tests and assistive technology read the same thing the styles do.
- **Components accept no `className` or `style`**; their props types leave them
  out, which is rule 7 enforced by TypeScript. State tones are typed too
  (`StateTone`, `BannerTone`, `ToastTone`).
- **Narrow screens** start below `40rem`, written literally in media queries
  because they cannot read custom properties. There and on touch screens
  controls grow to `--bf-control-lg`. The only other widths are `56rem` (the
  wide workspace) and `64rem` (a document's contents column); `rules.test.ts`
  refuses any other breakpoint.
- **Small type and overlays have tokens too**: uppercase state words use
  `--bf-tracking-label`, and a modal's backdrop `--bf-backdrop`, re-resolved
  in each theme scope.
- **Contrast** is checked in `tokens.test.ts` over the pairs components draw,
  in both themes. A new colour pair is added there in the same change.
- **The rules** above that can be read from source (no raw colours, no
  `--bf-raw-*`, no pixel font sizes or font names outside `tokens.css`, no
  hand-made controls in screens) are checked in `rules.test.ts`.
- **Screens are linted.** Outside this directory, `eslint.config.js` refuses
  native `<button>`, `<input>`, `<select>`, `<textarea>`, `<table>`, `<dialog>`
  and `<a>`, `className` or `style` on a design-system component, colour, type,
  border or shadow in an inline style, raw colours and `--bf-raw-*` in strings,
  and imports from inside this directory instead of its index.
  `screens-lint.test.ts` checks that those rules fire.
- **The inventory is checked** in `inventory.test.ts`: a row marked done must
  be exported from `index.ts` and named by a showcase specimen; every exported
  component needs a row (or a mention in one, like `ToastProvider`); a new
  component file that is not exported must be declared internal there.
- `pnpm guard` runs these three checks alone; CI runs it as its own step.

## Adding a component

1. Check rules 2 and 4 first.
2. Write it in this directory using tokens only.
3. Cover every state it can be in: rest, hover, focus-visible, pressed,
   disabled, loading, error, empty, and long content.
4. Keyboard and screen reader: reachable, operable, labelled, focus ring from
   `--bf-focus-ring`.
5. Add it to the showcase (`showcase/specimens.tsx`) in all its states.
6. Test it in `__tests__/`: its states, its keyboard use, and
   `expectNoA11yViolations`.
7. Export it from `index.ts`, and add or update its row in the inventory above.
