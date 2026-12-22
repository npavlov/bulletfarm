# Continuous integration

**The workflows are switched off.** All three are disabled in the repository's
GitHub settings, so a push or a pull request runs no checks, and neither does
the weekly identity scan. Until they are on again, whoever pushes runs the
checks: see [Before a push](#before-a-push). Releases do not need CI either
([release procedure](release.md)).

See their state, and switch them on again (this needs GitHub Actions minutes
and write access to the repository):

```bash
gh workflow list --all
gh workflow enable pack.yml
gh workflow enable control-center.yml
gh workflow enable identity.yml
```

When they are on, the three GitHub Actions workflows in `.github/workflows/` run
on every push to any branch and on every pull request. Each step runs a
command you can also run locally, listed below.

| Workflow | Jobs | What it proves |
|---|---|---|
| `pack.yml` — Pack checks | `Pack (macos-latest)`, `Pack (ubuntu-latest)` | gc and bd at the pack's floors accept the pack and a rendered city; every shell script parses; the contract tests pass. |
| `control-center.yml` — Control center checks | `Go`, `Web` | The Go service is formatted, vetted, statically checked, tested and builds, and its generated API code matches `api/openapi.yaml`. The web UI typechecks, lints, keeps to the design system, passes its tests and builds. |
| `identity.yml` — Identity scan | `Identity scan` | No forbidden names, secrets or private email addresses in the tracked files or in the commits being pushed. |

## Before a push

Run the parts for what you touched, and all of them before a release. Nothing
here spends tokens or writes to a forge.

```bash
# Always: names, secrets and addresses, in the files and the unpushed commits
tools/identity-scan.sh

# The pack: lint, a rendered city, the contract tests under /bin/bash
gc lint .
demo=$(mktemp -d) && git init -q "$demo/rig"
city/create.sh --render-only --city "$demo/city" --rig-name demo --rig-path "$demo/rig"
gc config show --validate --city "$demo/city"
tests/run.sh

# Formulas, gates or dispatch: the whole pipeline with fixture workers (macOS, needs Dolt and tmux)
BF_TEST_PIPELINE_LIVE=1 /bin/bash tests/pipeline/full_run_test.sh

# The Go service; staticcheck runs when it is installed
(cd control-center && make lint && make generate && git diff --exit-code -- internal/apigen && make test && make build)

# The web UI
(cd control-center/web && pnpm install --frozen-lockfile && pnpm generate:api --check \
  && pnpm typecheck && pnpm lint && pnpm guard && pnpm duplicates && pnpm test && pnpm build)
```

`make lint` uses the staticcheck version CI pins when you install that one:
`go install honnef.co/go/tools/cmd/staticcheck@VERSION`, with VERSION from
`.github/workflows/control-center.yml`.

**Linux.** CI runs the pack checks on Ubuntu too, where bash, `sed` and `grep`
differ from macOS. With Docker, from the repository root:

```bash
docker run --rm -e LANG=C.UTF-8 -v "$PWD":/src:ro golang:1.26 bash -c '
  set -e
  apt-get update -qq && apt-get install -y -qq jq ruby tmux procps >/dev/null
  git config --global --add safe.directory "*"
  git clone -q /src /work && cd /work
  .github/scripts/install-gas-city.sh /usr/local/bin
  gc lint .
  tests/run.sh'
```

It tests the last commit, in a clone inside the container. Run it from a
normal checkout: the Git directory of a linked worktree is outside it.

| Disabled check | Local replacement |
|---|---|
| Pack checks, macOS | the pack block and the pipeline line above, on a Mac |
| Pack checks, Ubuntu | the container above |
| Control center checks, Go and Web | the two control center blocks above |
| Identity scan, on a push or pull request | `tools/identity-scan.sh`, or the hook in [Locally](#locally) |
| Identity scan, weekly over the whole history | `tools/identity-scan.sh --all-history`; `tools/release.sh` always runs it |

## Pack checks

The job runs twice: on **macOS**, where `/bin/bash` is 3.2 (the bash an
operator's Mac has, and the one `tests/run.sh` runs every test under), and on
**Ubuntu**, with bash 5 and GNU `sed`, `grep` and coreutils. A script must work
with both.

| Step | Locally |
|---|---|
| Install gc and bd: `.github/scripts/install-gas-city.sh` downloads the releases from `github.com/gastownhall/gascity` and `github.com/gastownhall/beads` and checks them against the checksums published with each release. The versions are the floors: `requires_gc` in `pack.toml` and `BF_MIN_BD` in `lib/common.sh`, so raising a floor moves CI with it. | `brew install gastownhall/gascity/gascity` (brings `beads`) |
| `bash -n` on every tracked `*.sh` and every tracked file with a `sh`/`bash` shebang, under `/bin/bash`. | `tests/run.sh pack` (the layout test does the same for `*.sh` and `bin/`) |
| `gc lint .` | same |
| Render a city with `city/create.sh --render-only` and validate it with `gc config show --validate`. | see "Pack: Build & Test" in `AGENTS.md` |
| `tests/run.sh` — every contract test. With gc installed, `tests/city/create_test.sh` also checks the rendered city with gc. A test file that changes the checkout (`HEAD`, status, tracked or staged content) fails: tests write only to scratch directories. So does one that leaves the server of a scratch city's bead store running; the runner stops it, also after Ctrl-C. | same |
| Native pipeline on macOS with Dolt, tmux, fixture workers and an offline forge. It requires the full workflow to finish and the local remote to contain the checked revision. | `BF_TEST_PIPELINE_LIVE=1 /bin/bash tests/pipeline/full_run_test.sh` |

## Control center checks

`Go` (from `control-center/`; Go version from `go.mod`):

| Step | Locally |
|---|---|
| `make lint` — gofmt, `go vet`, staticcheck (pinned in the workflow) | `make lint` (staticcheck runs when installed) |
| `make generate`, then fail if `internal/apigen` changed | `make generate && git status internal/apigen` |
| `make test` | same |
| `make build` (with the placeholder UI: this job does not build the web UI) | same |

`Web` (from `control-center/web/`; pnpm at `packageManager`, Node from
`engines` in `package.json`):

| Step | Locally |
|---|---|
| `pnpm install --frozen-lockfile` | same |
| `pnpm generate:api --check` — check that the web client's types match the HTTP contract | `pnpm generate:api` to regenerate `src/api/schema.d.ts` |
| `pnpm typecheck` | same |
| `pnpm lint` — includes the design-system rules for screens | same |
| `pnpm guard` — the design-system guard tests alone, so a bypass shows as its own failed step | same |
| `pnpm duplicates` — copied code across the web UI, the Go service, the pack and its prompts; fails above the threshold in `.jscpd.json`. Runs locally only | same |
| `pnpm test` — every test, the guard included | same |
| `pnpm build` | same |

### The design-system guard

`control-center/web/src/design-system/README.md` is the contract. What can be
read from source is enforced:

- **`eslint.config.js`**, on screens (every file under `src/` outside
  `src/design-system/`, tests excepted): no native `<button>`, `<input>`,
  `<select>`, `<textarea>`, `<table>`, `<dialog>` or `<a>`; no `className` or
  `style` on a component imported from the design system; no colour, type,
  border or shadow in an inline `style`; no raw colours or `--bf-raw-*` in
  strings; imports from the design system's index only.
- **`rules.test.ts`**, on all sources: no raw colours, `--bf-raw-*`, pixel font
  sizes or font names outside `tokens.css`, no hand-made controls in screens.
- **`screens-lint.test.ts`**: the lint rules above fire, and stay quiet inside
  the design system and in tests.
- **`inventory.test.ts`**: every inventory row marked done is exported from
  `index.ts` and has a showcase specimen; every exported component has a row;
  a row marked planned exports nothing; every component file is exported or
  declared internal.

## Identity scan

The repository is public and must name no employer, customer, internal host,
team or person (`AGENTS.md`, "Nothing company-specific").
`tools/identity-scan.sh` fails when it finds one of:

- **A forbidden string** from the denylist (below). Matched case-insensitively
  as plain text; an entry starting with `re:` is an extended regular
  expression. Checked against tracked files, commit messages, and the author
  and committer of each commit.
- **Something that must never be public**, always on: private key blocks;
  GitHub, GitLab, AWS, Anthropic, OpenAI and Slack tokens; email addresses,
  except `noreply`/`no-reply` ones, GitHub noreply addresses, `git@host`
  remotes and the reserved domains (`example.com`, `.org`, `.net`, `*.example`,
  `*.test`, `*.invalid`, `localhost`). Checked against tracked files and commit
  messages.

### The denylist is never committed

Listing the forbidden names in a public repository would publish them. The
list comes from:

- **`BF_FORBIDDEN`**, a repository secret in CI (one entry per line). Set it
  with `gh secret set BF_FORBIDDEN < .identity-denylist`.
- **`.identity-denylist`** at the repository root, for local runs. It is
  gitignored, and the scan refuses to run if it is ever tracked.
  `BF_FORBIDDEN_FILE` points at a list elsewhere.

```text
# .identity-denylist — one entry per line; # starts a comment
Some Employer Name
internal-host.corp
re:jdoe[0-9]*
```

With no list, the scan runs the generic checks only and says so (a notice in
CI). That is what happens on pull requests from forks, which receive no
secrets.

In CI, the scan never prints the matched text: a finding names the file and
line, or the commit and message line, and the rule or list entry by number
(`denylist BF_FORBIDDEN #3`). Each entry is also masked in the log. Anyone who
can push a branch to this repository can change the workflow and read the
secret, so it protects against accidents, not against a collaborator.

### What is scanned

| Trigger | Files | Commits |
|---|---|---|
| Push | the pushed tree | the pushed range; the whole history for a new branch or a rewritten one |
| Pull request | the merge result | base..head of the pull request |
| Weekly schedule, manual run | the branch it runs on (the default branch for the schedule) | the whole history (a manual run can skip it) |

### Locally

```bash
tools/identity-scan.sh                       # working tree + commits not on any remote
tools/identity-scan.sh --all-history         # every commit reachable from HEAD
tools/identity-scan.sh --range origin/main..HEAD
tools/identity-scan.sh --help
```

Locally the matched text is shown (`--redact` hides it). Exit 0 clean, 1
found, 2 cannot run.

**Before every push.** This repository's hooks live in `.beads/hooks`
(`core.hooksPath`), managed by beads. To scan before each push, add this line
after the `END BEADS INTEGRATION` marker in `.beads/hooks/pre-push`:

```sh
tools/identity-scan.sh --pre-push "$@" || exit 1
```

`--pre-push` reads the refs git is pushing on stdin and scans each pushed tree
and range. If an earlier hook has consumed stdin, it falls back to `HEAD` and
the commits not yet on a remote. That file is tracked, so the line would apply
to every clone; without it, run the scan by hand before pushing.
