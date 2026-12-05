# Bullet Farm — brand kit

**One line:** a production line for software — a spec goes in, a reviewed
merge request comes out.

**Idea behind the mark:** a rain of bullets. Three brass cartridges come down
at 45 degrees, tip first, each with a black pixel outline, a highlight stripe
and a broken trail behind it, onto a ploughed field.

## Files

All SVGs are generated — edit `generate.py` (bullet positions, sizes, colours), then run
`python3 brand/generate.py`.

| File | Use |
|---|---|
| `mark.svg` | The mark alone, 32 × 32 pixels. Avatars, app icon. |
| `favicon.svg` | One bullet with its trail, 16 × 16, on the ink ground. For sizes under 32 px. |
| `lockup-on-dark.svg` | Mark + wordmark for dark surfaces. README header. |
| `lockup-on-light.svg` | Mark + wordmark for light surfaces. |
| `icon-architect.svg` | The architect (the planning agent). |
| `icon-witness.svg` | Code review track. |
| `icon-guzzoline.svg` | Token spend. |
| `icon-close.svg`, `icon-check.svg`, `icon-chevron-down.svg`, `icon-sort-up.svg`, `icon-sort-down.svg`, `icon-copy.svg`, `icon-more.svg`, `icon-alert.svg`, `icon-plus.svg` | Interface icons. The control center draws them in the current text colour, so they read in both themes. |

All icons are 8 × 8 pixels and single-colour; the control center's `PixelIcon`
takes their colour from design tokens, never from the SVG.

## Rules for the pixels

- Scale by whole numbers only (×2, ×4, ×8 …) and never smooth: use
  `image-rendering: pixelated` for raster copies; the SVGs carry
  `shape-rendering="crispEdges"`.
- Keep one mark-pixel of clear space per four pixels of mark width.
- Do not rotate, outline, add gradients or shadows, or recolour the mark.
- Smallest size: 32 px for the mark (use the favicon below that), 108 px wide
  for the lockup.

## Colour

| Token | Hex | Role |
|---|---|---|
| ink | `#16212b` | Ground. The night the farm works through. |
| panel | `#22313d` | Raised surfaces on ink. |
| sand | `#ecdcae` | Text on ink. |
| brass | `#dba23c` | The brand colour. Primary actions, the wordmark's second line. |
| rust | `#c4532b` | Failures, spend warnings. |
| sprout | `#86c24f` | Success, a gate that passed, a merged run. |
| steel | `#7d93a1` | Secondary text, borders. |

Shades used only inside the mark: brass `#f8dc8c` / `#96611a`, rust `#f0b48c` /
`#7a2f17`, soil `#6b4a33` / `#46301f`, trail `#465a68`, outline `#0b1116`.

Brass is the only accent for interface chrome. Rust and sprout carry state and
are never decoration.

## Type

| Role | Face | Where |
|---|---|---|
| Display | Press Start 2P | Product name, page titles, big numbers. Short strings only. |
| Text | IBM Plex Sans | Everything people read. |
| Data | IBM Plex Mono | Ids, token counts, logs, code. |

The wordmark is drawn from its own 5 × 7 pixel letters in `generate.py`, not
typeset.

## Names

| Name | What it is |
|---|---|
| Bullet Farm | The product. CLI: `bulletfarm`. |
| Rig | The repository the farm works on. |
| Architect | The strong model that reads a spec, writes its technical design and plans the crew. |
| Hands | The implementers the architect assigns. |
| Code Review | One-off and automatic review of PRs/MRs. |
| Guzzoline | Token spend and budgets. |
| Harvest | A finished run: the merge request it produced. |

## Voice

Plain, short, a little dry. Say what happened and what to do next. The farm
metaphor lives in the names; sentences stay literal.

- Yes: "Run stopped: the plan is waiting for your approval."
- No: "Howdy, farmer! Your crops need some love."
