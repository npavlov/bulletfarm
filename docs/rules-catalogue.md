# Rule files of each harness

Bullet Farm gives every agent the rig's rules, whichever harness runs it
(see "Reads every harness's rules" in `AGENTS.md`). This page lists, for each
harness, which files hold those rules, how the harness finds them, how they
import other files and how they are scoped to paths.

Run `lib/rules.sh /path/to/worktree` at any location to print the normalized
rules as a JSON array. Pack scripts can source `lib/rules.sh` and call
`bf_rules_collect WORKTREE`. Pass the worktree root. The collector reads the
working copies of tracked files and writes diagnostics to stderr on failure.
It needs Git and Ruby 2.6 or newer with its standard YAML and JSON libraries.

The four settings files in R10 are read from the worktree root. For Codex,
the collector reads the root TOML key `project_doc_fallback_filenames` as an
array of single- or double-quoted filenames, including comments, trailing
commas and arrays split over lines. For Aider, `read` accepts a single
repository-relative path or a YAML list of such paths.

Researched on 2026-12-04 against the official documentation linked under each
harness. Where the documentation is silent or two official pages disagree, the
page says so; nothing here is filled in by guesswork. Two vendors have moved
their documentation since the earlier versions most tutorials quote:

- `cursor.com/docs/*` now answers with a 308 redirect to
  `docs.grok.com/build/agents-window/*` ("Grok Build"). Those pages describe
  the same `.cursor/rules` format and are treated here as Cursor's current
  official documentation.
- `docs.windsurf.com/*` now redirects to `docs.devin.ai`. Windsurf's agent
  (Cascade) is now "Devin Local" in "Devin Desktop", which shares its harness
  with Devin CLI and still imports the Windsurf rule files.

## How to read the tables

The last column of every table is what Bullet Farm does with the file:

| Action | Meaning |
|---|---|
| **always** | Include the text for every agent. |
| **scoped** | Include the text with its globs; it applies only to work on matching paths. |
| **index** | Include only the path and description; the agent reads the file when the description fits its task. |
| **ignore** | Do not include. Personal, user-level, machine-level, account-level, not prose, or only a person can invoke it. |

## Rules for the collector that hold for every harness

These decisions define how the collector combines files from different
harnesses. The [accepted proposals](#decided-proposals) record the choices
where those harnesses differ.

- **R1. Read the run's worktree, tracked files only.** List candidates with
  `git ls-files` in the worktree. Untracked and ignored files are never rules.
  This removes personal files that are gitignored by convention
  (`CLAUDE.local.md`, `AGENTS.local.md`), and it removes the `.gc/`, `.claude/`
  and `.agents/` files gc itself writes into the rig root, so Bullet Farm never
  feeds its own generated prompts back into the bundle. Submodules are not
  entered (`git ls-files` does not recurse into them).
- **R2. Nothing outside the repository.** Never read the home directory
  (`~/.claude`, `~/.codex`, `~/.gemini`, `~/.copilot`, `~/.cursor`, `~/.devin`,
  `~/.kiro`, `~/.junie`, `~/.config/...`), system or managed-policy paths,
  account-side settings (Cursor user and team rules, Copilot personal and
  organization instructions), or anything an import or a symlink resolves to
  outside the worktree. Those belong to the person or the machine, not to the
  rig.
- **R3. Personal names are ignored even when tracked:** `CLAUDE.local.md`,
  `AGENTS.local.md`. They are personal by definition in every harness that
  reads them.
- **R4. Union, not first match.** Every harness reads a subset of these files
  and some read only one (Zed takes the first match; Claude Code by default
  skips `AGENTS.md` when a `CLAUDE.md` exists). Bullet Farm reads all of them,
  then de-duplicates (R7). This matches Claude Code's
  `claude-md-and-agents-md` mode.
- **R5. A directory's own file is scoped to that directory.** A rule file found
  in a subdirectory (nested `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, a nested
  `.claude/rules/` ...) gets the scope `<dir>/**`, combined with any globs of
  its own. Harnesses load these at different times (Claude Code on demand,
  Gemini CLI at startup, Codex only between the project root and the working
  directory), but all of them mean "guidance for this part of the tree".
  Bullet Farm runs agents at the worktree root, so "the working directory" is
  always the root.
- **R6. Description-only rules become an index; manual rules are dropped.**
  Rules the harness pulls in when the model judges them relevant (Cursor
  "Apply Intelligently", Windsurf/Devin `model_decision`, Kiro `auto`) keep
  that behaviour as **index** entries. Rules a person must invoke by name
  (Cursor manual, Windsurf/Devin `manual`, Kiro `manual`) are **ignored**:
  nobody invokes them inside a run.
- **R7. Each file appears once.** Resolve symlinks to the real path, and hash
  the text. A file already emitted is not emitted again, whether it is reached
  again by name, by symlink (`CLAUDE.md -> AGENTS.md`) or by import
  (`CLAUDE.md` containing `@AGENTS.md`). A rule whose text is empty after
  frontmatter removal and de-duplication is dropped.
- **R8. Imports follow the importing file's harness.** `@path` in Claude-family
  and Gemini files and `#[[file:...]]` in Kiro files are expanded in place,
  within that harness's depth limit; references that are not inlined by their
  own harness (Cursor `@file`, Markdown links) are left as text. An import
  inherits the scope of the file that imports it.
- **R9. Frontmatter is metadata, not text.** It is parsed for scope and then
  removed from the text, as Claude Code does. Block-level HTML comments are
  removed from Claude-family files (Claude Code strips them before injection).
- **R10. Honour the rig's own committed configuration that changes discovery**:
  `claudeMdExcludes` in a tracked `.claude/settings.json`, `context.fileName`
  in a tracked `.gemini/settings.json`, `project_doc_fallback_filenames` in a
  tracked `.codex/config.toml`, `read:` in a tracked `.aider.conf.yml`. Local
  and user-level settings files are ignored (R2).

## Claude Code

Source: <https://code.claude.com/docs/en/memory>,
<https://code.claude.com/docs/en/large-codebases>

| File | Location | Loaded | Import / scope | Bullet Farm |
|---|---|---|---|---|
| Managed `CLAUDE.md` | `/Library/Application Support/ClaudeCode/CLAUDE.md`, `/etc/claude-code/CLAUDE.md`, `C:\Program Files\ClaudeCode\CLAUDE.md`; or `claudeMd` in managed settings | Always, first | `@path` | ignore (machine policy) |
| `~/.claude/CLAUDE.md`, `~/.claude/rules/**/*.md` | Home | Always, before project files | `@path`, `paths` | ignore (user) |
| `CLAUDE.md` or `.claude/CLAUDE.md` | Working directory and every ancestor | At launch | `@path` | always (repo root) |
| `CLAUDE.md`, `.claude/CLAUDE.md` | Subdirectories below the working directory | On demand, when Claude reads/writes/edits a file in that subdirectory | `@path` | scoped `<dir>/**` |
| `CLAUDE.local.md` | Beside any `CLAUDE.md` | Like `CLAUDE.md`, appended after it in the same directory | `@path` | ignore (personal; meant to be gitignored) |
| `.claude/rules/**/*.md` without `paths` | Project `.claude/` (recursive, subfolders allowed) | At launch, same priority as `.claude/CLAUDE.md` | `@path` | always |
| `.claude/rules/**/*.md` with `paths` | Same | When Claude reads/writes/edits a matching file | `paths` globs | scoped |
| `.claude/rules/` in a subdirectory | `<dir>/.claude/rules/` | On demand | `paths` relative to `<dir>` | scoped `<dir>/**` plus `paths` |
| `AGENTS.md`, `.claude/AGENTS.md` | Working directory, ancestors, subdirectories | Default: only when no `CLAUDE.md`/`.claude/CLAUDE.md`/`CLAUDE.local.md` exists at or above the working directory; configurable | `@path` expanded | see [AGENTS.md](#agentsmd-the-cross-tool-file) |
| `AGENTS.local.md`, `AGENTS.override.md`, `.agents/**` | | Never read by Claude Code | | see their own rows |
| `.claude/settings.json`, `skills/`, `commands/`, `agents/`, `hooks` | | Not instructions | | ignore (only `claudeMdExcludes` is honoured, R10) |

**Order and precedence.** Files are concatenated, never overridden. Order is
managed, user, then from the filesystem root down to the working directory;
inside one directory `CLAUDE.local.md` comes after `CLAUDE.md`. User rules come
before project rules. In mode `claude-md-and-agents-md`, each directory's
`CLAUDE.md` files come first and its `AGENTS.md` after them. Conflicts are not
resolved: "Claude may pick one arbitrarily".

**Imports.** `@path/to/file` anywhere in the text. Relative paths resolve
against the file that contains the import, not the working directory. Absolute
and `~/` paths are allowed (an import outside the working directory needs a
one-time approval). Imported files can import others, **maximum depth four
hops**. A space in a path must be escaped as `\ `; an unescaped space ends the
path; a quoted path is not imported. Imports inside Markdown code spans and
fenced code blocks are not expanded. Imports are expanded in `AGENTS.md` too
when Claude Code reads it.

**Path scoping.** `.claude/rules/*.md` frontmatter field `paths`: a YAML list
or a comma-separated string. It is the only field read; others are ignored.
Unparseable YAML is ignored and the rule loads as if it had no `paths`
(always). Brace expansion is supported (`src/**/*.{ts,tsx}`), with a budget of
1,000 expanded patterns and 4 MiB per rule; a pattern over the budget is used
unexpanded and matches nothing. An unparseable `[` makes that one pattern match
nothing. Patterns are relative to the directory that contains the rule's
`.claude` folder, and follow gitignore-like anchoring:

| Pattern | Matches |
|---|---|
| `**/*.ts` | `.ts` anywhere under the base |
| `src/**/*` | everything under `<base>/src/` |
| `*.md` | `.md` **anywhere** under the base |
| `/*.md` | `.md` directly in the base only |
| `src/components/*.tsx` | `.tsx` directly in `<base>/src/components/` |

**Other behaviour.** Block-level HTML comments in `CLAUDE.md` are stripped
before injection (comments inside code blocks are kept). Symlinks in
`.claude/rules/` are followed; a target outside the working directory is
treated as an external import, and then only rules without `paths` load.
`claudeMdExcludes` (glob patterns matched against absolute paths, any settings
layer, arrays merge) skips files.

**Size.** No hard limit. Recommendation: under 200 lines per `CLAUDE.md`.

**Not confirmed.** What ends an unescaped `@path` other than a space (trailing
punctuation such as `@README.`), whether `@` must be preceded by whitespace
(an e-mail address in text), and what happens to an import whose target does
not exist. The collector should require `@` at the start of a line or after
whitespace, strip trailing `.,;:)` and leave a missing target as literal text.

## OpenAI Codex CLI

Source: <https://learn.chatgpt.com/docs/agent-configuration/agents-md>
(redirect target of `developers.openai.com/codex/guides/agents-md`),
<https://learn.chatgpt.com/docs/config-file/config-reference>,
<https://learn.chatgpt.com/docs/config-file/config-advanced>,
<https://learn.chatgpt.com/docs/agent-configuration/rules>

| File | Location | Loaded | Import / scope | Bullet Farm |
|---|---|---|---|---|
| `AGENTS.override.md`, else `AGENTS.md` | `$CODEX_HOME` (default `~/.codex`) | Always, first; first non-empty file only | none | ignore (user) |
| `AGENTS.override.md`, else `AGENTS.md`, else each `project_doc_fallback_filenames` entry | Each directory from the project root down to the working directory | Once per session | none | root: always; deeper: scoped `<dir>/**` |
| `AGENTS.md` below the working directory | | Not read | | scoped `<dir>/**` (R5) |
| `.codex/config.toml` | Project root down to the working directory (trusted projects only) | Settings, not instructions | | ignore (only `project_doc_fallback_filenames` is honoured, R10) |
| `model_instructions_file` (config key) | Path set in config | Replaces Codex's built-in instructions | | ignore (system prompt, not a rule) |
| `.codex/rules/*.rules` | Project `.codex/` (trusted only), `~/.codex/rules/` | Command-approval policy in Starlark (`prefix_rule(...)`) | | ignore (not prose, despite the name) |

**Discovery.** The project root is the nearest ancestor containing a marker
from `project_root_markers` (default: a directory containing `.git`; `[]`
disables the upward search and makes the working directory the root). Each
directory contributes **at most one** file: `AGENTS.override.md` if present,
otherwise `AGENTS.md`, otherwise the first fallback name. Empty files are
skipped.

**Order and precedence.** Global file first, then root down to the working
directory, joined with blank lines. "Files closer to your current directory
override earlier guidance because they appear later in the combined prompt."
A `## Code Review Rules` section in the `AGENTS.md` nearest the governed code
applies to GitHub code review; Bullet Farm keeps the section in the text.

**Imports and scoping.** None documented. Scope comes only from directory
nesting.

**Size.** `project_doc_max_bytes`, default **32 KiB**. The official pages
disagree on what it limits: the AGENTS.md guide says that once the *combined*
size reaches the limit Codex stops adding files; the configuration reference
says "maximum bytes read from `AGENTS.md`"; the advanced configuration page
says "how much to read from *each* `AGENTS.md` file". Not resolved.

**Not confirmed.** Whether a project-level `AGENTS.override.md` is meant to be
committed or kept local (the docs do not say).

## Cursor

Source: <https://docs.grok.com/build/agents-window/rules> (redirect target of
`cursor.com/docs/rules` and `cursor.com/docs/context/rules`),
<https://docs.grok.com/build/agents-window/help/customization/rules>

| File | Location | Loaded | Import / scope | Bullet Farm |
|---|---|---|---|---|
| `.cursor/rules/**/*.mdc` | Project; subfolders allowed | By frontmatter, see below | `globs`, `description`, `alwaysApply` | by frontmatter |
| `.cursor/rules/**/*.md` | Project | Ignored by Cursor (no frontmatter); read by Devin CLI and the Grok Build terminal | | always, frontmatter honoured if present (open question) |
| `.cursorrules` | Project root | Legacy, "will be deprecated"; the migration path is an Always Apply rule | none | always |
| `AGENTS.md` | Root and any subdirectory | Always; nested files combine with parents, more specific wins; nested ones apply when working on files in that directory or below | none | see [AGENTS.md](#agentsmd-the-cross-tool-file) |
| `CLAUDE.md` | Project root | Read "the same way" as `AGENTS.md`, always applied whatever its frontmatter says | | see Claude Code |
| `~/.cursor/rules` | Home | User rule files, not synced | | ignore (user) |
| User rules, Team rules | Account / dashboard | | | ignore (account; not in the repository) |

**Frontmatter of `.mdc` rules:**

| `alwaysApply` | `description` | `globs` | Cursor | Bullet Farm |
|---|---|---|---|---|
| `true` | any | any | Always included; globs and description ignored | always |
| `false` | any | set | Auto-attached when a matching file is in context | scoped |
| `false` | set | absent | Agent reads the description and pulls it in when relevant | index |
| `false` | absent | absent | Only when `@`-mentioned in chat | ignore |

`globs` is a comma-separated string (`docs/**/*.md, docs/**/*.mdx`). `*` is one
path segment, `**` any number of directories; `*.ts` matches only the root,
`**/*.ts` matches anywhere. Cursor writes `globs` unquoted
(`globs: src/**/*.tsx`), and a value that starts with `*` is not valid YAML (it
reads as an alias), so the collector must parse Cursor frontmatter leniently:
one `key: value` per line, value taken as a raw string; also accept a YAML
list.

**Imports.** A file mention such as `@service-template.ts` in a rule is **not
inlined**: the agent reads the file with its tools when needed. The collector
leaves it as text.

**Order and precedence.** Team rules, then project rules, then user rules;
"earlier sources take precedence when guidance conflicts". Rules are identified
by full path; same-named rules in different folders both apply.

**Size.** Recommendation: under 500 lines per rule.

**Not confirmed.** Whether `.cursor/rules/` directories inside subdirectories
are read and what their globs are relative to (the current docs only describe
subfolders of the root `.cursor/rules/`). Whether `.cursorrules` still loads
today (the help page calls it legacy but does not say it stopped working).

## Gemini CLI

Source: <https://github.com/google-gemini/gemini-cli/blob/main/docs/cli/gemini-md.md>,
<https://github.com/google-gemini/gemini-cli/blob/main/docs/reference/memport.md>,
<https://github.com/google-gemini/gemini-cli/blob/main/docs/reference/configuration.md>

| File | Location | Loaded | Import / scope | Bullet Farm |
|---|---|---|---|---|
| `~/.gemini/GEMINI.md` (or the configured name) | Home | Always | `@path` | ignore (user) |
| `GEMINI.md` (or the configured name) | Working directory and each parent up to the first directory with a `.git` (`context.memoryBoundaryMarkers`, default `[".git"]`) or the home directory | At startup | `@path` | root: always; ancestors above the repository: ignore (R2) |
| `GEMINI.md` (or the configured name) | Subdirectories below the working directory, skipping ignore patterns such as `node_modules`, `.git`; at most `context.discoveryMaxDirs` (default 200) directories; respects `.gitignore` and `.geminiignore` by default | At startup | `@path` | scoped `<dir>/**` |
| `GEMINI.md` near a file a tool touches | That location and ancestors "up to a trusted root" | Just in time | `@path` | covered by the rows above |
| `.gemini/settings.json` | Project | Settings | | ignore (only `context.fileName` is honoured, R10) |

**Configurable name.** `context.fileName` takes a string or a list, for example
`["AGENTS.md", "CONTEXT.md", "GEMINI.md"]`. Default `GEMINI.md`. Each listed
name is searched in every location above.

**Order and precedence.** Global, then project root and ancestors, then
subdirectories. All files are concatenated with separators naming their
origin; "content from files lower in this list (more specific) typically
overrides or supplements content from files higher up". The finer order is not
specified (`/memory show` displays it).

**Imports.** `@./file.md`, `@../file.md`, `@./dir/file.md` relative to the
importing file; absolute `@/abs/path.md`. Default **maximum depth 5**
(configurable). Circular imports are detected and stopped. Imports inside code
blocks and inline code spans are ignored. Imports are only allowed from
permitted directories (`validateImportPath`). `context.importFormat` exists;
its values are not documented.

**Scoping.** None besides directory nesting.

**Size.** No limit documented.

**Not confirmed.** Supported file types for imports, the default allowed
directories for imports, the values of `context.importFormat`, and whether a
relative import without `./` (`@file.md`) is accepted (the examples always
use `./` or `../`).

## GitHub Copilot

Source: <https://docs.github.com/en/copilot/how-tos/configure-custom-instructions/add-repository-instructions>,
<https://docs.github.com/en/copilot/reference/custom-instructions-support>,
<https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-custom-instructions>,
<https://code.visualstudio.com/docs/agents/reference/custom-instructions-reference>

| File | Location | Loaded | Import / scope | Bullet Farm |
|---|---|---|---|---|
| `.github/copilot-instructions.md` | Repository (CLI also: working directory and directories between) | Always, on every surface | `@relative` (CLI) | always |
| `.github/instructions/**/*.instructions.md` | Repository, subfolders allowed | When `applyTo` matches a file Copilot works with (cloud agent, code review, CLI, IDE chats) | `applyTo`, `excludeAgent`; no `@` expansion | by frontmatter |
| `AGENTS.md` | Anywhere; nearest in the tree takes precedence (cloud agent); root, working directory, intermediate and nested in the path of a touched file (CLI) | Cloud agent, code review, CLI, VS Code | `@relative` (CLI) | see [AGENTS.md](#agentsmd-the-cross-tool-file) |
| `CLAUDE.md`, `.claude/CLAUDE.md`, `GEMINI.md` | Repository root (cloud agent); standard locations (CLI) | Cloud agent, code review, CLI | `@relative` in `CLAUDE.md` only | see Claude Code / Gemini CLI |
| `REVIEW.md` | Repository | Copilot code review on GitHub.com only | | always, audience `review` (open question) |
| `~/.copilot/copilot-instructions.md`, `~/.copilot/instructions/**/*.instructions.md`, `COPILOT_CUSTOM_INSTRUCTIONS_DIRS` | Home / environment | Personal | | ignore (user) |
| Personal and organization instructions | GitHub settings | | | ignore (account) |

**`*.instructions.md` frontmatter:**

| Field | Meaning | Bullet Farm |
|---|---|---|
| `applyTo` | Comma-separated globs relative to the repository root (`*.py` root only, `**/*.py` anywhere). `**` alone means every file. No default. | globs; `**` → always |
| `description` | VS Code "Local" harness may load the file on demand when the task fits | index, when there is no `applyTo` |
| `name` | Display name | ignore |
| `excludeAgent` | `"code-review"` or `"cloud-agent"`: that feature does not read the file. The CLI also skips files with `"cloud-agent"`. | `"code-review"` → audience `implement`; `"cloud-agent"` → audience `review` |
| none of `applyTo`/`description` | Manual attachment only | ignore |

**Imports (Copilot CLI).** In `.github/copilot-instructions.md`, `AGENTS.md`
and `CLAUDE.md`: `@` followed by a relative path; read immediately; references
inside referenced files are followed (no depth limit documented). Targets must
stay inside the repository; absolute paths and `~/` paths are not loaded. Not
expanded in `GEMINI.md` or `*.instructions.md`. VS Code treats Markdown links as
pointers, not inclusions.

**Order and precedence.** Repository-wide and matching path-specific
instructions are both used. Across types: personal, then repository, then
organization. No order is defined between `AGENTS.md`, `CLAUDE.md` and
`GEMINI.md`; the CLI removes identical duplicates.

**Size.** No limit on the current pages. Copilot code review used to read only
the first 4,000 characters of an instructions file; a GitHub changelog of
2026-06-12 announces that limit's removal (found by search; some translated
pages still state it).

**Not confirmed.** Where `REVIEW.md` must sit and its format (the code review
page and a 2026-07-17 changelog only say it is read). Whether path-specific
globs in a nested `.github/` directory are relative to that directory.

## Windsurf (now Devin Local / Devin CLI)

Source: <https://docs.devin.ai/desktop/devin-local/customizations> (redirect
target of `docs.windsurf.com/windsurf/cascade/memories`),
<https://docs.devin.ai/cli/extensibility/rules>

| File | Location | Loaded | Import / scope | Bullet Farm |
|---|---|---|---|---|
| `.windsurfrules` | Project root (Devin CLI: any level) | Always-on, legacy | none | always |
| `.windsurf/rules/*.md` | Project root and each directory down to the working directory; subdirectories lazily | By `trigger` frontmatter | `trigger`, `globs`, `description` | by frontmatter; nested: scoped `<dir>/**` plus globs |
| `.windsurf/global_rules.md` | Project | Always-on; skipped when `.devin/global_rules.md` exists | none | always (unless the `.devin` one exists) |
| `.devin/rules/*.md` | Same as `.windsurf/rules/`, preferred | By `trigger` | same | by frontmatter |
| `.devin/global_rules.md` | Project | Always-on | none | always |
| `AGENTS.md`, `AGENT.md`, `CLAUDE.md` | Root at start; subdirectories lazily | Always-on | none | see [AGENTS.md](#agentsmd-the-cross-tool-file) |
| `AGENTS.local.md` | Beside `AGENTS.md` | Always-on, personal, meant to be gitignored | | ignore (personal) |
| `.cursor/rules/*.md`, `.cursor/rules/*.mdc`, `.claude/` | Project | Read for compatibility (`read_config_from` in `.devin/config.json`) | Cursor frontmatter | see Cursor / Claude Code |
| `~/.devin/rules/*.md`, `~/.devin/global_rules.md`, `~/.config/devin/AGENTS.md`, `~/.claude/CLAUDE.md`, old `~/.codeium/windsurf/memories/global_rules.md` | Home | Always-on | | ignore (user) |

**`trigger` frontmatter:**

| `trigger` | Meaning | Bullet Farm |
|---|---|---|
| `always_on` | Every session | always |
| `glob` | When the agent works with files matching `globs` (example: `globs: "**/*.test.ts"`) | scoped |
| `model_decision` | When the agent judges the rule's `description` relevant | index |
| `agent` | Listed as a valid value by Devin CLI; meaning not documented | index (assumed like `model_decision`) |
| `manual` | Only when invoked | ignore |
| absent | Not documented | always (assumed) |

**Imports.** None documented.

**Size.** The current official pages give none. The 6,000 / 12,000 character
limits quoted widely for Windsurf could not be confirmed from a primary
source: secondary sources disagree whether 12,000 is per workspace file or the
total across all rules.

**Not confirmed.** The base directory for `globs` (root, or the directory that
holds the nested `.windsurf/rules/`); whether `globs` may be a list; whether
`.windsurf/global_rules.md` means a file in the project or the old user-level
file (the Devin page lists it among project files).

## AGENTS.md, the cross-tool file

Source: <https://agents.md/> and the harness pages above.

| File | Read by | Bullet Farm |
|---|---|---|
| `AGENTS.md` at the repository root | Codex, Claude Code (default only without `CLAUDE.md`), Cursor, Copilot, Gemini CLI (via `context.fileName`), Devin/Windsurf, Zed, Junie, Kiro, Cline, Grok Build | always |
| `AGENTS.md` in a subdirectory | Codex (only between root and working directory), Claude Code (on demand), Cursor, Copilot, Devin, Kiro, Grok Build | scoped `<dir>/**` |
| `AGENT.md` (singular) | Devin, Zed, Grok Build | same as `AGENTS.md` |
| `AGENTS.override.md` | Codex only; replaces `AGENTS.md` in its directory | replaces that directory's `AGENTS.md` (open question) |
| `AGENTS.local.md` | Devin (personal) | ignore |

AGENTS.md has no frontmatter and no required format. The convention: "The
closest AGENTS.md to the edited file wins; explicit user chat prompts override
everything."

## CONTRIBUTING.md

Source: <https://docs.github.com/en/communities/setting-up-your-project-for-healthy-contributions/setting-guidelines-for-repository-contributors>

No harness documentation found in this research loads `CONTRIBUTING.md` on its
own. Bullet Farm includes it because it holds the rig's human conventions
(branching, commit messages, review) that agents must follow too.

| File | Location | Bullet Farm |
|---|---|---|
| `CONTRIBUTING` (case-insensitive name, any extension, usually `.md`) | `.github/`, repository root, `docs/`; GitHub picks the first in that order | always; only the first found in GitHub's order, so one copy is included |

## Other agent rule files

| Harness | File | Location | Loaded / scope | Imports | Bullet Farm | Source |
|---|---|---|---|---|---|---|
| Cline | `.clinerules/*.md`, `.cline/rules/*.md` | Project root (both searched) | No frontmatter: always. Frontmatter `paths:` (list of globs; `*`, `**`, `?`, `[abc]`, `{a,b}`): when any pattern matches a file in context. `paths: []`: never. Invalid YAML: always, raw text. | none | always / scoped; `paths: []` ignore | <https://docs.cline.bot/customization/cline-rules> |
| Cline | `.clinerules` as a single file | Project root | Always (legacy; not on the current page, but read by Zed and named by Claude Code's `/init`) | none | always | same |
| Cline | `~/Documents/Cline/Rules`, `~/.cline/rules`, `~/Cline/Rules`, `~/.agents/AGENTS.md` | Home | Always | | ignore (user) | same |
| Aider | `CONVENTIONS.md` (by convention) or any file | Wherever `read:` in `.aider.conf.yml`, `--read` or `/read` points | Only when configured; read-only context | none | always, when a tracked `.aider.conf.yml` lists it (R10) | <https://aider.chat/docs/usage/conventions.html> |
| Zed | `.rules`, `.cursorrules`, `.windsurfrules`, `.clinerules`, `.github/copilot-instructions.md`, `AGENT.md`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md` | Project | **First match only**, in that priority order | none | `.rules`: always; the others per their own rows (R4) | <https://zed.dev/docs/ai/instructions> |
| Zed | `~/.config/zed/AGENTS.md` | Home | Personal | | ignore (user) | same |
| Junie | `.junie/AGENTS.md` | Project root | Preferred; per the IDE plugin docs used alone when present | none | always | <https://junie.jetbrains.com/docs/guidelines-and-memory.html> |
| Junie | `AGENTS.md` + `.junie/playbook.md` + `.junie/rules/*.md` | Project root | Combined, when `.junie/AGENTS.md` is absent | none | always (each) | same |
| Junie | `.junie/guidelines.md`, `.junie/guidelines/` | Project root | Legacy, still supported | none | always | same |
| Junie | `~/.junie/AGENTS.md` | Home | Global | | ignore (user) | same |
| Kiro | `.kiro/steering/*.md` | Project root | Frontmatter `inclusion`: `always` (default), `fileMatch` with `fileMatchPattern` (string or list), `auto` with `name` + `description`, `manual` | `#[[file:path]]` relative to the workspace root; `#[[file:path:start-end]]`; `#[[folder:path]]` lists one level | always / scoped / index / ignore | <https://kiro.dev/docs/steering/> |
| Kiro | `AGENTS.md` | Root and subdirectories | Always, no inclusion modes; `#[[file:...]]` relative to its folder | `#[[file:...]]` | see AGENTS.md | same |
| Kiro | `~/.kiro/steering/` | Home | Global; workspace wins on conflict | | ignore (user) | same |
| Grok Build terminal | `.grok/rules/*.md`; also plain `*.md` directly in `.cursor/rules/` and `.claude/rules/` (not recursive, no `.mdc`, frontmatter stripped, not applied) | Every directory from the repo root to the working directory | Always; nested `AGENTS.md` scoped to its subtree; reads `AGENTS.md`, `Agents.md`, `AGENT.md`, `CLAUDE.md`, `Claude.md`; skips gitignored files | none | always; nested: scoped `<dir>/**` | <https://docs.grok.com/build/features/project-rules> |

Kiro `#[[file:...]]` references are expanded like imports (R8); the nesting
depth is not documented, so the collector applies depth 1 and leaves deeper
references as text. `#[[folder:...]]` is left as text.

**Not confirmed.** The base directory of Cline `paths` and Kiro
`fileMatchPattern` (assumed: repository root). Whether Junie reads nested
`AGENTS.md` files. Whether Zed looks below the worktree root.

## Discovery list for the collector

Every tracked file (R1) whose repository-relative path matches one of these
patterns is a candidate. `<d>/` means "the root or any directory".

| # | Pattern | Family | Default action |
|---|---|---|---|
| 1 | `.github/CONTRIBUTING*`, `CONTRIBUTING*`, `docs/CONTRIBUTING*` (first match only) | contributing | always |
| 2 | `<d>/AGENTS.override.md`, else `<d>/AGENTS.md`, plus `<d>/AGENT.md` | agents-md | root always, nested scoped |
| 3 | `<d>/` + each `project_doc_fallback_filenames` entry, only where 2 found nothing | codex | as 2 |
| 4 | `<d>/CLAUDE.md`, `<d>/.claude/CLAUDE.md`, `<d>/.claude/AGENTS.md` | claude | as 2 |
| 5 | `<d>/GEMINI.md` and each `context.fileName` entry | gemini | as 2 |
| 6 | `<d>/.claude/rules/**/*.md` | claude | by `paths` |
| 7 | `.github/copilot-instructions.md` | copilot | always |
| 8 | `.github/instructions/**/*.instructions.md` | copilot | by `applyTo` |
| 9 | `REVIEW.md` | copilot | always, audience `review` |
| 10 | `.cursorrules` | cursor | always |
| 11 | `.cursor/rules/**/*.mdc`, `.cursor/rules/**/*.md` | cursor | by frontmatter |
| 12 | `<d>/.windsurfrules` | windsurf | always |
| 13 | `<d>/.devin/global_rules.md`, else `<d>/.windsurf/global_rules.md` | windsurf | always |
| 14 | `<d>/.devin/rules/*.md`, `<d>/.windsurf/rules/*.md` | windsurf | by `trigger` |
| 15 | `.clinerules` (file), `.clinerules/**/*.md`, `.cline/rules/**/*.md` | cline | by `paths` |
| 16 | `.rules` | zed | always |
| 17 | `.junie/AGENTS.md`, `.junie/playbook.md`, `.junie/rules/*.md`, `.junie/guidelines.md`, `.junie/guidelines/**/*.md` | junie | always |
| 18 | `.kiro/steering/*.md` | kiro | by `inclusion` |
| 19 | `<d>/.grok/rules/*.md` | grok | always |
| 20 | files listed under `read:` in `.aider.conf.yml` | aider | always |

Always excluded, whatever matched: `CLAUDE.local.md`, `AGENTS.local.md`
(R3); anything matched by a tracked `claudeMdExcludes` (R10); anything
resolving outside the worktree (R2); everything under `.codex/`, `.gemini/`,
`.agents/`, `.claude/` except the `CLAUDE.md`, `AGENTS.md` and `rules/` entries
above (settings, skills, commands, hooks, Codex command rules).

The `<d>/` forms with a directory other than the root give the scope
`<d>/**` (R5). The `.claude/rules`, `.windsurf/rules` and `.devin/rules`
directories under `<d>` give the same directory scope.

## Normalized model

The collector turns every included file into one **rule** with these fields:

| Field | Type | Meaning |
|---|---|---|
| `source` | path | Repository-relative path of the file the text came from, `/`-separated. Unique within a bundle (R7). |
| `harness` | enum | Family that defines the file's format: `agents-md`, `claude`, `codex`, `cursor`, `gemini`, `copilot`, `windsurf`, `cline`, `zed`, `junie`, `kiro`, `grok`, `aider`, `contributing`. |
| `activation` | enum | `always`, `globs`, `description`. Manual rules never reach the model (R6). |
| `scope` | `"always"` or list of globs | `"always"` when `activation` is `always` and the file is at the root; otherwise a list of canonical globs (below), the directory scope and the file's own globs combined. A rule in `<dir>` with globs `G` gets each `G` re-based under `<dir>/` (Claude `paths`), or intersected with `<dir>/**` where the harness's base is the root. |
| `description` | string, optional | From frontmatter `description`; required when `activation` is `description`. |
| `audience` | enum | `all` (default), `implement`, `review`. From Copilot `excludeAgent` and `REVIEW.md`. Lets Code Review specialists get review-only rules. |
| `text` | string | Body with frontmatter removed (R9), imports expanded (R8), HTML block comments removed for `claude`, trimmed. Empty for `description` rules is allowed: the agent reads `source` itself. |
| `imports` | list of paths | Files expanded into `text`, in order, for attribution and de-duplication. |
| `order` | integer | Position in the bundle, 0-based. |
| `sha256` | hex | Hash of `text`, for de-duplication and for the run record. |
| `bytes` | integer | Size of `text`, so the injector (bf-0bl.2.4) can account for the bundle's size. |

**Order.** General first, specific last; a later rule wins a conflict, as in
Claude Code, Codex and Gemini CLI. Sort by:

1. directory depth of the rule's directory scope (root first), then the
   directory path;
2. within one directory: `contributing`, then the `AGENTS.md` family, then
   `CLAUDE.md`, `GEMINI.md` and the other single files in the order of the
   discovery list, then rule directories;
3. within one rule directory: `always` rules, then `globs` rules, then
   `description` rules, each by path.

**Canonical glob dialect.** Repository-root relative, `/`-separated, no leading
`/` or `./`; `*` matches inside one segment, `**` matches zero or more
segments, `?` one character, `[...]` a class; braces are expanded at collection
time into separate patterns (with Claude's budget of 1,000). Conversion:

| Source | Conversion |
|---|---|
| Claude `paths` | Relative to the directory holding `.claude`. A pattern with no `/` gets `**/` in front (`*.md` → `**/*.md`); a leading `/` is removed (anchored); then the base directory is prefixed. |
| Copilot `applyTo`, Cursor `globs`, Windsurf/Devin `globs`, Cline `paths`, Kiro `fileMatchPattern` | Split on commas (or take the list), trim, already root-anchored (`*.py` stays root only). `**` alone means `always`. |
| Nested directory files | `<dir>/**` |

A rule is **in force** for a piece of work when any of its globs matches a
path the work reads or changes. Use
`lib/rules.sh --select WORKTREE implement|review [PATH_OR_GLOB...]`
(`bf_rules_select` in a sourced shell) for the assignment. Pass its paths
relative to the worktree and quote each glob so the shell passes it verbatim.
Directories and globs select tracked files. Exact paths also cover planned
files before creation. When a new path is identified, include it explicitly
before working on it. With no paths, selection gives the audience's global
rules and global description index. Selected records retain their original
order and provenance. For the checkout of a reviewed change the collector reads
the branch that change targets (`inputs/target` beside it), and fails without it.

Gas City appends the shared `bulletfarm-rig-rules` fragment to every pack
role's prompt. Sessions claim their assignment after startup. The fragment
instructs the agent to run `lib/rules.sh --prompt WORKTREE AUDIENCE [PATH_OR_GLOB...]`
after the claim, using the worktree and paths of that assignment. The helper
prints source, scope and body for applicable rules, or a description for an
index entry. Its limit is 32 KiB of UTF-8 including headers, newlines and
warnings. When the selected rules exceed that limit it keeps whole entries,
giving later, more specific rules first choice of space. The retained
entries are printed in their original order with a warning. The full JSON
selection remains available through `--select`.

## Decided proposals

The owner accepted all eight proposals on 2026-12-04; the collector
(bf-0bl.2.2) implements them as written:

1. **R3**: ignore `CLAUDE.local.md` and `AGENTS.local.md` even when someone has
   committed them.
2. **R4**: read every harness's files (union), even where the rig's own
   harness would read only one of them, so a stale `.cursorrules` is included
   next to a current `AGENTS.md`.
3. **R5**: nested files are scoped to their directory, never always-on.
4. **R6**: description-only rules become an index the agent reads on demand;
   manual-only rules are dropped.
5. **`AGENTS.override.md`**: follow Codex (it replaces that directory's
   `AGENTS.md`) although no other harness reads it.
6. **`.cursor/rules/*.md`**: include them although Cursor itself ignores them.
7. **`REVIEW.md`**: include it for reviewers only (`audience: review`).
8. **R10**: honour the rig's committed `claudeMdExcludes`, `context.fileName`,
   `project_doc_fallback_filenames` and `.aider.conf.yml read:`.

## What could not be confirmed

Collected from the sections above:

- Codex `project_doc_max_bytes`: per file or combined (official pages
  disagree).
- Windsurf/Devin character limits per rule and in total; the base directory of
  `globs`; the meaning of `trigger: agent` and of a missing `trigger`.
- Cursor: nested `.cursor/rules/` in subdirectories; whether `.cursorrules`
  still loads.
- Claude Code: what ends an `@path` besides a space, `@` inside words, missing
  import targets.
- Gemini CLI: the allowed import directories, `context.importFormat` values,
  `@file.md` without `./`.
- Copilot: placement and format of `REVIEW.md`; base of `applyTo` in nested
  `.github/` directories; the removal of the code-review 4,000-character limit
  rests on a changelog seen only through search.
- Cline `paths` and Kiro `fileMatchPattern` base directory; Kiro reference
  depth.
- Junie nested `AGENTS.md`; Junie plugin docs and CLI docs disagree on whether
  `.junie/AGENTS.md` is used alone or combined, and older plugin pages still
  name `.junie/guidelines.md` as the default.
- Zed below the worktree root.
- No harness's documentation found here loads `CONTRIBUTING.md`; including it
  is Bullet Farm's own choice (bf-0bl.2).
