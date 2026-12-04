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
  `ThemeToggle` in the top bar switches them by setting `data-theme` on the root
  element. Every semantic colour token has a value in both themes, so a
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

Status: **planned** until the component exists in this directory; update the
row when it lands.

### Actions

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Button` | tone: primary, secondary, danger, ghost · size: sm, md, lg · loading, disabled | One primary per view. Danger asks for confirmation through `ConfirmDialog`. | planned |
| `IconButton` | same tones and sizes | Requires an accessible label. | planned |
| `Link` | inline, standalone | External links say where they go. | planned |
| `Menu` | — | Actions behind a "more" button. | planned |

### Input

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Field` | — | Label, hint and error around any control. Every control sits in one. | planned |
| `TextField` | text, number, search, multiline | | planned |
| `Select` | — | | planned |
| `Checkbox` | — | | planned |
| `Switch` | — | For on/off that applies at once: enable a review order, auto mode. | planned |
| `SegmentedControl` | — | Two to four exclusive choices: manual / automatic, GitHub / GitLab. | planned |
| `ThemeToggle` | — | Night / Day. One instance, in the top bar. | planned |
| `TagInput` | — | Lists in filters: authors, labels, path globs. | planned |

### Status and data

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Pill` | tone: ok, wait, bad, idle | The state vocabulary above. Always has a word. | planned |
| `Count` | — | A small number on a tab or row. | planned |
| `Stat` | — | One big figure with a label and unit. | planned |
| `Meter` | tone follows value | Budget used against its limit. | planned |
| `SegmentBar` | — | A run's units as coloured segments. | planned |
| `DataTable` | density: regular, compact · sortable columns | Numeric columns right-aligned in the data face. Scrolls inside itself. | planned |
| `KeyValue` | — | Label and value pairs: run details. | planned |
| `Chart` | bar, line, stacked bar | Token spend over time, by role, by model. Colours from tokens only. | planned |
| `Mono` | inline, block | Ids, paths, commands. Block has a copy button. | planned |
| `Diff` | — | A file's changes. | planned |
| `LogView` | — | Streaming text in a sunken well. | planned |
| `Markdown` | — | A spec and the plan written into it. | planned |

### Structure

| Component | Variants | Notes | Status |
|---|---|---|---|
| `AppShell` | — | Top bar with the mark, primary tabs, content area. | planned |
| `Tabs` | primary (app), secondary (inside a view) | | planned |
| `Panel` | plain, titled | The one container. No nested panels. | planned |
| `Stack`, `Row`, `Grid` | gap from space tokens | Layout primitives screens are allowed to use. | planned |
| `PageHeader` | — | Title in the display face, actions on the right. | planned |
| `Divider` | — | | planned |
| `EmptyState` | — | Says what will appear here and offers the first action. | planned |

### Feedback and overlays

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Dialog` | — | | planned |
| `ConfirmDialog` | regular, danger | Names the thing and the consequence. | planned |
| `Toast` | tone: ok, bad, idle | Says what happened. | planned |
| `Banner` | tone: wait, bad, idle | Persistent: "connected read-only", "supervisor is not running". | planned |
| `Tooltip` | — | Never the only place information lives. | planned |
| `Loader` | inline, block | Pixel animation, stepped. | planned |
| `Skeleton` | — | For lists that load. | planned |

### Brand and product pieces

| Component | Variants | Notes | Status |
|---|---|---|---|
| `Logo` | mark, lockup, favicon | From `brand/`. Never redrawn in a screen. | planned |
| `PixelIcon` | size: sm, md, lg | Named icons from one sprite set. New icons are drawn on the 8 px grid and added to the set. | planned |
| `RunCard` | — | One run in a list: title, id, crew, tokens, `Pill`, `SegmentBar`. | planned |
| `PlanView` | — | The architect's plan: units, crew size, what was not needed. | planned |
| `OrderCard` | — | A review order: forge, repository, filters, `Switch`. | planned |
| `PairDevice` | — | QR code, link with copy, countdown of the one-time code. | planned |
| `DeviceRow` | — | A paired device with revoke. | planned |

## Adding a component

1. Check rules 2 and 4 first.
2. Write it in this directory using tokens only.
3. Cover every state it can be in: rest, hover, focus-visible, pressed,
   disabled, loading, error, empty, and long content.
4. Keyboard and screen reader: reachable, operable, labelled, focus ring from
   `--bf-focus-ring`.
5. Add it to the showcase page so it can be looked at in isolation.
6. Add or update its row in the inventory above.
