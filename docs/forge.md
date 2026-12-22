# The forge interface

`lib/forge.sh` is the one place Bullet Farm talks to a forge. The pipeline
opens draft PRs/MRs through it, and Code Review reads PRs/MRs and posts comments
through it. GitHub goes through the `gh` CLI and GitLab through `glab`; every
call is `<cli> api -i`, so status codes, pagination and rate-limit headers are
handled the same way on both.

In Code Review, only the gate calls the writing operations (`post_*`, `reopen_thread`, labels).
Reviewers record findings; they never call this library to write.

## Selecting a forge

| Variable | Meaning |
|---|---|
| `BULLETFARM_FORGE` | `github` or `gitlab` |
| `BULLETFARM_FORGE_REPO` | GitHub `owner/name`; GitLab `group[/subgroup]/project` (URL-encoded for you) |
| `BULLETFARM_FORGE_HOST` | optional: GitHub Enterprise or self-hosted GitLab host. Default `github.com` / `gitlab.com`. Always passed as `--hostname`, so the current directory's git remote never chooses the host |

`bf_forge_use FORGE REPO [HOST]` sets all three.

### A rig's forge

A rig's forge is configured in the city's settings file,
`<city>/.gc/bulletfarm.conf` (git config format). `bulletfarm init` and
`bulletfarm rig add` ask for these values and write them; edit them with
`git config --file <city>/.gc/bulletfarm.conf rig.<name>.<key> <value>`:

```ini
[rig "widgets"]
	forge = github
	host = github.com
	repository = example-org/widgets
```

| Key | Meaning | Overridden by |
|---|---|---|
| `rig.<name>.forge` | `github` or `gitlab` | `BULLETFARM_FORGE` |
| `rig.<name>.repository` | GitHub `owner/name`; GitLab `group[/subgroup]/project`. `rig.<name>.repo` is read when `repository` is absent | `BULLETFARM_FORGE_REPO` |
| `rig.<name>.host` | the forge's host name | `BULLETFARM_FORGE_HOST` |
| `rig.<name>.forgeConfigDir` | the forge CLI's configuration directory, exported to gates as `GH_CONFIG_DIR` or `GLAB_CONFIG_DIR` (see [push credentials](#push-credentials)); setup records it | `BULLETFARM_FORGE_CONFIG_DIR` |

A value that is neither set nor in the environment comes from the rig's
`origin` remote: its host, its path, and the forge the host implies
(`github.com` is GitHub, a host containing `gitlab` is GitLab). A rig whose
origin is a local path or another machine's bare repository shows none of
them, so it needs `forge` and `repository` set.

`lib/rig-dir.sh` reads them: `bf_resolve_rig` sets `BF_RIG_FORGE`,
`BF_RIG_FORGE_REPO` and `BF_RIG_FORGE_HOST`, `bf_rig_forge` adds the origin's
values, and `bf_rig_forge_check` prints which setting to fix when the result
cannot be used. Dispatch records the result on the run (`bf.forge`,
`bf.forge_repo`, `bf.forge_host`), and every later forge call for that run
uses the recorded values first.

`bulletfarm preflight` (run by every dispatch) fails its `forge` check when
the forge kind is unknown and its `forge-repo` check when the repository is
missing or malformed, so a run that could never open its draft is not
started. The publication gate checks the same configuration again before it
runs the project checks or pushes anything. A configuration error there is a
hard failure: the gate exits 1, names the setting, and marks the attempt so
gc fails the step once instead of retrying it. Fix the setting, then resume
the run (`bulletfarm resume RUN`): the publication gate runs again on the
verified run branch, with no agent work and at most one draft. A forge or network error while pushing
or opening the draft is temporary: the gate repeats the call for a while
([profile.md](profile.md#when-the-forge-or-the-bead-store-does-not-answer)) and
exits 75 when the outage lasts longer, which uses the attempt.

Authentication is the CLI's own: `gh auth login` / `glab auth login`, or the
tokens they read (`GH_TOKEN`, `GITLAB_TOKEN`, ...). Gates do not run in the
operator's shell, so what a gate can read differs; see the next section.

### Push credentials

Gas City runs a gate's exec check in a reduced environment: `HOME` is the
city directory, `PATH` is one gc builds itself, and only `TMPDIR` and the
`GC_*` and `BEADS_*` variables pass. Gates add the operator's `PATH` to it
([the environment of a gate](profile.md#the-environment-of-a-gate)). A forge call or `git push` that works in the operator's
shell can therefore fail in the publication gate:

- gh and glab look for their configuration under the city and find no login
  (`To get started with GitHub CLI, please run: gh auth login`);
- git reads no global configuration, so a global credential helper (the
  system keychain, or what `gh auth setup-git` wrote) does not apply, and an
  https push fails (`Invalid username or token`);
- a login kept only in the macOS keychain, which is found through `HOME`, is
  out of reach;
- the shell's exported tokens and terminal are not there.

An ssh push URL works when the key comes from ssh-agent (ssh finds the home
directory from the password database, not from `HOME`).

What Bullet Farm does about it (`lib/forge-env.sh`, `lib/rig-credentials.sh`):

- **The CLI's configuration directory.** Every forge call (`lib/forge.sh`)
  and the publication gate's push export `GH_CONFIG_DIR` (GitHub) or
  `GLAB_CONFIG_DIR` (GitLab): `rig.<name>.forgeConfigDir` from the city's
  settings, which setup records from the operator's environment; else the
  variable already set; else the CLI's default under `XDG_CONFIG_HOME` or
  the user's home from the password database. The login there must be
  readable from a file: `gh auth login --insecure-storage` (gh keeps its
  token in the keychain by default), or glab's default storage.
- **The city's forge env file**, `<city>/.gc/bulletfarm/forge.env`, holds
  tokens for gates, as an alternative to the CLI's login:

  ```bash
  # chmod 600; keys: GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN
  # GITHUB_ENTERPRISE_TOKEN GITLAB_TOKEN GL_TOKEN
  GH_TOKEN=<token>
  ```

  It lives in the city, outside every repository. It must be a regular file
  owned by the user with no group or other permission bits; otherwise every
  forge call and the push stop with a configuration error that names the
  fix (the gate halts; values never reach a message). Forge calls and the
  push export its tokens.
- **The rig's own credential helper.** For an https origin, git in the gate
  needs a helper in the rig's own configuration. The forge CLI's helper
  reads the CLI's login or the exported token:

  ```bash
  git -C <rig> config credential.https://github.com.helper ''
  git -C <rig> config --add credential.https://github.com.helper '!gh auth git-credential'
  # GitLab: '!glab auth git-credential' for the GitLab host
  ```

  The empty value first drops the helpers configured before it (system and
  global), so the operator's shell also asks only the forge CLI and a stale
  keychain token there cannot hide a difference.

Where each part is checked or set:

- **Setup.** `bulletfarm init` and `bulletfarm rig add` record
  `rig.<name>.forgeConfigDir` and offer to write the rig-local helper when
  origin's push URL is https, the forge CLI is on `PATH` and the rig does not
  already ask only that helper. `--yes` accepts the offer.
- **Preflight** runs its `forge` (`gh auth status`) and `forge-push` checks
  in the environment gc gives a gate (`bf_gate_sandbox`: `HOME` is the city,
  `PATH` is the gates' own, only `TMPDIR`, `GC_*` and `BEADS_*` pass, no
  terminal), with the same configuration directory and forge env file.
  `forge-push` pushes the
  rig's HEAD to `refs/heads/bulletfarm/preflight-check` with
  `git push --dry-run`, which authenticates for the push and writes nothing.
  A failure names the cause and the fixes above. `forge-env` reports the
  forge env file when one exists.
- **The publication gate** pushes with `GIT_TERMINAL_PROMPT=0`. A refused
  authentication (`Authentication failed`, `Invalid username or token`,
  `could not read Username`, HTTP 401/403, `Permission denied (publickey)`),
  a forge that refuses the CLI's login while opening the draft
  (`lib/forge.sh` exit 4) and an unsafe forge env file are hard failures:
  the gate exits 1, halts the step (`lib/gate-halt.rb`) so gc does not retry
  it, and names the cause. The role gate recorded the verified revision
  (`bf.verified_head`) before the push, so after fixing the credentials
  `bulletfarm resume RUN` runs only the publication gate on that revision:
  no agent works and no tokens are spent. Any other push failure is
  repeated for a while as an outage, except a commit origin rejected; then the
  gate exits 75.

## Calling it

As a library:

```bash
. lib/forge.sh
bf_forge_use gitlab example-group/tools/widgets
bf_forge_list_prs | jq -r '.[] | select(.draft | not) | .number'
```

As a command, with the same operations in kebab case:

```bash
lib/forge.sh --forge github --repo example-org/widgets get-pr 7
lib/forge.sh post-review 7 review.json      # forge from the environment
```

Every operation runs in a subshell with its own temp directory; nothing it
sets leaks into the caller.

## Operations

`N` is the PR number on GitHub and the MR IID on GitLab. Body arguments are
files, so text with quotes, backticks or newlines needs no escaping.

| Function | Command | Prints |
|---|---|---|
| `bf_forge_list_prs` | `list-prs` | array of **PR** |
| `bf_forge_config` | `config` | `{forge, repository, host}` after validation, without a request; exit 2 when unusable |
| `bf_forge_get_repo` | `get-repo` | `{repository, default_branch}` from the repository metadata |
| `bf_forge_get_pr N` | `get-pr N` | **PR** |
| `bf_forge_find_change BRANCH` | `find-change BRANCH` | the open **PR** whose source is that branch, with `changed_lines: null`, or `null` |
| `bf_forge_changed_paths N` | `changed-paths N` | array of **File** |
| `bf_forge_diff N [--raw]` | `diff N [--raw]` | `{number, diff}`; with `--raw` the plain unified diff |
| `bf_forge_review_threads N` | `review-threads N` | `{number, head_sha, threads}`: Bullet Farm's own review threads, see [below](#bullet-farms-own-threads) |
| `bf_forge_reopen_thread N THREAD` | `reopen-thread N THREAD` | `{number, thread, resolved: false}`; GitLab only |
| `bf_forge_post_review N REVIEW_FILE` | `post-review N FILE` | **ReviewResult** |
| `bf_forge_post_inline N PATH LINE SIDE BODY_FILE [KEY]` | `post-inline ...` | **ReviewResult** with one comment |
| `bf_forge_post_summary N BODY_FILE [KEY]` | `post-summary ...` | **ReviewResult** with only a summary |
| `bf_forge_add_label N LABEL` | `add-label N LABEL` | `{number, labels}` after the change |
| `bf_forge_remove_label N LABEL` | `remove-label N LABEL` | `{number, labels}` after the change |
| `bf_forge_open_draft SOURCE TITLE BODY_FILE [TARGET]` | `open-draft ...` | `{number, url, existing}` |
| `bf_forge_read_body N` | `read-body N` | `{number, state, draft, body}`: the description exactly as stored, `""` when empty |
| `bf_forge_update_body N BODY_FILE` | `update-body N FILE` | `{number, url}` after replacing the whole description; title, labels and draft state are not sent |
| `bf_forge_read_issue N` | `read-issue N` | **Issue** |
| `bf_forge_checks N SHA` | `checks N SHA` | **Checks** of exactly that revision |
| `bf_forge_checks_many N:SHA...` | `checks-many N:SHA...` | array of `{number, head_sha, state, counts?, reason?}` for up to 100 changes |
| `bf_forge_check_excerpt ID` | `check-excerpt ID` | `{id, excerpt, truncated, unavailable?}`: the end of a failed check's log |

### Shapes

**PR**

```json
{"number": 7, "title": "Add retry to the fetch client", "author": "alice-dev",
 "labels": ["enhancement"], "draft": false, "state": "open",
 "source_branch": "feature/retry", "target_branch": "main",
 "head_sha": "3f1c2b7e…", "updated_at": "2026-11-30T10:00:00Z",
 "changed_lines": 10, "url": "https://…/7"}
```

- `state` is `open`, `closed` or `merged` (a list holds only `open`).
- `changed_lines` is added plus removed lines.
- `title` has no draft prefix: GitLab marks drafts with `Draft:` in the title;
  the shape strips it and reports `draft: true`.
- `updated_at` is UTC, `YYYY-MM-DDTHH:MM:SSZ`.
- `author` is `ghost` when the forge has no author (a deleted account).

**File**

```json
{"path": "docs/fetching.md", "old_path": "docs/fetch.md", "status": "renamed",
 "additions": 0, "deletions": 0}
```

`status` is `added`, `modified`, `deleted` or `renamed`; `old_path` equals
`path` unless renamed.

**Issue**

```json
{"number": 12, "title": "Export reports as CSV", "body": "…",
 "labels": ["spec", "reports"], "state": "open", "url": "https://…/12"}
```

`state` is `open` or `closed`; `body` is `""` when empty.

**Checks**

```json
{"number": 7, "head_sha": "3f1c2b7e…", "change_head_sha": "3f1c2b7e…", "state": "failed",
 "counts": {"passed": 2, "failed": 1, "running": 0, "skipped": 1, "unknown": 0},
 "checks": [
   {"id": "github-check:9002", "name": "lint", "group": "CI", "state": "failed", "result": "failure",
    "required": true, "may_fail": false, "url": "https://…/job/9002", "detail": "2 issues found"}]}
```

See [Check results](#check-results).

**Review file** (input of `post_review`)

```json
{"summary": "Two findings need attention before merge.",
 "comments": [
   {"path": "src/client/fetch.js", "line": 15, "side": "new",
    "body": "Retry count is hard-coded.", "key": "f1"}]}
```

- An optional top-level `head_sha` pins the review to its observed commit.
  The adapter checks it before writing comments.
- `side` is `new` (the line number in the PR's version, the default) or `old`
  (the line number before the change, for a removed line).
- `summary` is a string, or `{"body": "…", "key": "…"}`, or absent.
- `key` is optional; see idempotency below.

**ReviewResult**

```json
{"number": 7, "head_sha": "3f1c2b7e…",
 "comments": [
   {"kind": "inline", "key": "f1", "status": "posted", "id": "9101",
    "url": "https://…", "path": "src/client/fetch.js", "line": 15, "side": "new"}],
 "summary": {"kind": "summary", "key": "summary", "status": "posted", "id": "…", "url": "…"},
 "counts": {"posted": 1, "fallback": 0, "skipped": 0, "failed": 0}}
```

`status` per comment:

| Status | Meaning |
|---|---|
| `posted` | posted where asked: an inline comment on its line, or the summary |
| `fallback` | posted, but as a plain PR/MR comment starting with `` `path:line` ``, because the line is not in the diff or the forge refused the position |
| `skipped` | a comment with the same key is already there; nothing was written |
| `failed` | not posted; the entry carries `error: {kind, message}` |

`summary` is `null` when the review file has none. One failed comment does
not stop the rest; the exit code is that of the first failure.

### Existing review discussions

`bf_forge_discussions NUMBER` (CLI operation `discussions NUMBER`) reads
human feedback from the watched change. GitHub includes inline threads,
conversation comments and submitted review bodies. GitLab includes the
notes and replies in merge request discussions. Each entry has a stable
forge-scoped ID, thread ID, author and body. Positions and resolution state
are included when the source exposes them. System notes, identified bot
accounts and Bullet Farm's marked posts are excluded.

`bf_forge_feedback NUMBER` (CLI `feedback NUMBER`) also includes authored
automation comments and existing Code Review posts for explicit operator selection.
System events and pending reviews are excluded.

### Bullet Farm's own threads

`bf_forge_review_threads` finds what Code Review posted earlier by the key in
its [marker](#idempotency). The marker has to end the first comment of a thread,
and of several threads with one key the oldest counts: a key is unknown until it
is posted, so a copy is always younger. Each entry is
`{key, thread, url, outdated, resolved, resolved_by}`, with `resolved_by`
`person`, `push` or `null`. The forges differ when a push changes the commented
line:

| | GitHub | GitLab |
|---|---|---|
| the thread becomes outdated | yes (`isOutdated`) | yes: its position keeps the older head |
| and resolved | never | when the project resolves outdated threads automatically |
| `resolved_by` | always `person` | `push` when GitLab's note "changed this line in version …" stands in the thread, by the same user and at most 10 seconds after `resolved_at`; else `person` |

GitHub tells what is resolved only through GraphQL. A comment that is not in a
thread (a [fallback](#shapes)) cannot be resolved. `bf_forge_reopen_thread`
opens a GitLab thread again that a push resolved; on GitHub it is a usage error.

### Check results

`bf_forge_checks` reads what the project's CI says about one revision of a
change: GitHub check runs and commit statuses together, or the jobs of the
GitLab pipeline GitLab judges that revision by. Nothing here waits for a CI,
starts it, or writes to the forge.

The answer is bound to the SHA the caller names. `change_head_sha` is the
change's current head, which differs when someone pushed since.

| `state` of a check | GitHub | GitLab |
|---|---|---|
| `passed` | success | success |
| `failed` | failure, error, timed out, cancelled, action required, startup failure | failed, canceled |
| `running` | queued, in progress, pending, waiting, expected | created, pending, preparing, running, scheduled, a blocking manual job |
| `skipped` | skipped, neutral | skipped, an optional manual job |
| `unknown` | stale, or a word this library does not know | a word this library does not know |

`result` keeps the forge's own word. `required` is `true` or `false` when the
forge says so and `null` when it does not: GitHub's branch rules for this PR;
on GitLab, a job that may not fail in a project that merges only when the
pipeline succeeds. `may_fail` marks a GitLab job with `allow_failure`.

The overall `state` is `failed` when a check that may not fail failed, else
`running`, else `unknown`, else `passed` when at least one check passed, else
`skipped`. It is `none` when the forge reports no check at all. On GitHub a
required check that never reported keeps the state `running`. Only the latest
run of the same workflow and job counts, so a superseded, cancelled run does
not fail the change. A GitLab pipeline that fails without a failed job (an
invalid configuration, an external status, a child pipeline) is listed as a
check of its own.

A forge that cannot be read is never a state: the operation fails with its
kind as any other does, so a missing permission (`auth`, exit 4), a rate limit
(`rate_limited`, exit 5) and "no checks" stay apart. Callers that show checks
turn a failure into `unknown` with the reason. A GitHub token needs read
access to checks, commit statuses and Actions.

`bf_forge_checks_many` answers for many changes with one GraphQL request for
up to twenty (GitHub) or a hundred (GitLab) of them; the runs list uses it.
A revision the forge does not know, or a merge request that has moved on, is
`unknown` with a `reason`.

`bf_forge_check_excerpt` returns the end of a failed job's log, at the line
where the job failed: at most 80 lines and 8 KiB, without terminal codes and
the runner's timestamps. A check from another GitHub app has no job log; its
own summary is used. `unavailable` says why there is no excerpt.
`lib/log-excerpt.rb` replaces known token formats, private keys, URL logins,
authorization headers and values assigned to names such as `password`, `token`
or `api_key` with `[redacted]`. That is a second net behind the forge's own
masking, not a guarantee: a secret the CI prints in another form stays.

Who reads them:

| Reader | When |
|---|---|
| `bulletfarm checks [RUN]`, `show`, `status --finished` | when the command runs |
| `getRunChecks`, `listRunChecks` (panel, MCP `get_run_checks`, `list_run_checks`) | when a view is open; answers are kept in memory for 30 and 60 seconds and never stored |
| Code Review | once, when the inputs are prepared (`inputs/checks.json`) |
| `bulletfarm rework --failing-checks` | when the operator asks for that rework |

### Local paths

What Bullet Farm writes to a forge names no place on the operator's machine.
`lib/local-paths.rb` replaces, wherever they stand in the text (quoted,
shell-escaped, after `--flag=`, inside a URL):

| Path | Becomes |
|---|---|
| the home of the account that runs the gate, and `~name` | `~` |
| the city | `{city}` |
| the checkout of any rig of the city | `{repository}` |
| a run's or unit's worktree; the folder that holds them | `{worktree}`; `{worktrees}` |
| the user's temporary directory, and what lies in `/tmp` | `{tmp}` |

`open_draft` (title and description) and `post_review` (every comment and the
summary) do this themselves, and refuse to write when they cannot.
`update_body` sends what it is given, because most of a description is what
people wrote; the gate cleans the Verification section it puts there. A review
keeps `/tmp/…`, which can be part of the code it quotes. Local records (the
run's verification, receipts, `report.json`, `show`, the panel) keep the real
paths. Commits are not rewritten: a path in a committed file, such as
`.bulletfarm/profile.toml`, is published as it is.

### Idempotency

Every posted body ends with an invisible marker:

```
<!-- bulletfarm-review key=f1 -->
```

Before posting, `post_review` reads every existing comment on the PR/MR (all
pages: review comments and conversation comments on GitHub, notes on GitLab)
and skips any comment whose key is already present, so a rerun posts only
what is new. The marker, not the author, decides: no need to know which
account the CLI is logged in as.

Keys may hold `A-Za-z0-9._:-`; anything else becomes `_`. Without a key, an
inline comment's key is the first 16 hex digits of the SHA-1 of
`path|side|line|body`, so rewording a finding posts it again. Callers that
want a finding to stay one comment across reruns give it a stable key (a
fingerprint of file, rule and line). The summary's default key is `summary`:
one summary per PR/MR, unless the caller puts e.g. the head SHA in its key.

### Inline positions

The line is looked up in the file's hunks first:

| Line is | GitHub | GitLab (`position[...]`) |
|---|---|---|
| added (`side: new`) | `line`, `side: RIGHT` | `new_line` |
| context (either side) | `line`, `side: RIGHT` or `LEFT` | `old_line` and `new_line` |
| removed (`side: old`) | `line`, `side: LEFT` | `old_line` |
| not in the diff | fallback comment, no positioned attempt | same |

GitHub comments are pinned to the PR's head commit (`commit_id`). GitLab
positions carry `base_sha`, `start_sha` and `head_sha` from the MR's
`diff_refs` and both `old_path` and `new_path` (they differ for a renamed
file). A position refused by the forge (GitHub 422, GitLab 400) becomes a
fallback comment, and so does a GitLab discussion that comes back as a plain
note rather than a `DiffNote`.

## Exit codes and errors

| Code | Kind | When |
|---|---|---|
| 0 | | success |
| 1 | `error` | anything else: a 4xx not listed here, 5xx after retries, an unexpected response |
| 2 | `usage` | bad arguments, no or unknown forge, malformed repository, `gh`/`glab`/`jq` missing |
| 3 | `not_found` | 404 or 410: no such PR/MR, issue or repository (GraphQL `NOT_FOUND` too) |
| 4 | `auth` | 401; 403 that is not a rate limit; the CLI not logged in |
| 5 | `rate_limited` | still rate limited after the retries, or the wait would exceed the cap |

On failure stdout carries one error object and stderr one readable line:

```json
{"error": {"kind": "not_found", "code": 3, "http_status": 404,
           "message": "not found: GET repos/example-org/widgets/pulls/404 (Not Found)"}}
```

`http_status` is `null` when no HTTP response came back (the CLI failed first).

## Rate limits, retries, pagination

- A rate limit is a 429, a 403 with `X-RateLimit-Remaining: 0` or
  `Retry-After` or "rate limit" in the message, or a GraphQL `RATE_LIMITED`
  error. The wait is `Retry-After` when given, else the reset header
  (`X-RateLimit-Reset` on GitHub, `RateLimit-Reset` on GitLab) minus now, else
  2, 4, 8 seconds.
- 5xx responses are retried with the same 2, 4, 8 second backoff.
- At most `BF_FORGE_RETRIES` retries (default 3). A wait longer than
  `BF_FORGE_MAX_WAIT` seconds (default 60) is not slept: the call fails at
  once with exit 5 and says when to try again. A scheduled order simply tries
  on its next run.
- Lists are read 100 per page, following `Link: rel="next"` (both forges) or
  `X-Next-Page` (GitLab); the GitHub PR list follows GraphQL cursors. More
  than `BF_FORGE_MAX_PAGES` pages (default 50) is an error, never a silently
  short list.

## What it calls

| Operation | GitHub | GitLab |
|---|---|---|
| list | GraphQL `repository.pullRequests(states: OPEN)` | `GET projects/:id/merge_requests?state=opened`, then `…/:iid/diffs` per MR for the line count |
| get | `GET repos/:r/pulls/:n` | `GET …/merge_requests/:iid` + `…/diffs` |
| find by branch | `GET repos/:r/pulls?state=open&head=OWNER:BRANCH` | `GET …/merge_requests?state=opened&source_branch=BRANCH` |
| changed paths | `GET repos/:r/pulls/:n/files` | `GET …/merge_requests/:iid/diffs` |
| diff | `GET repos/:r/pulls/:n` with `Accept: application/vnd.github.diff`; on 406 (too large) assembled from `…/files` | assembled from `…/diffs` |
| existing comments | `GET …/pulls/:n/comments` and `GET …/issues/:n/comments` | `GET …/merge_requests/:iid/notes` |
| own threads | GraphQL `pullRequest.reviewThreads`, `GET …/issues/:n/comments` | `GET …/merge_requests/:iid` and `…/discussions` |
| open a thread again | | `PUT …/merge_requests/:iid/discussions/:id` with `resolved: false` |
| inline comment | `POST …/pulls/:n/comments` | `POST …/merge_requests/:iid/discussions` |
| summary, fallback | `POST …/issues/:n/comments` | `POST …/merge_requests/:iid/notes` |
| add label | `GET labels/:name`, `POST labels` if missing, `POST issues/:n/labels` | `GET labels/:name`, `POST labels` if missing, `PUT merge_requests/:iid` `add_labels` |
| remove label | `DELETE issues/:n/labels/:name` (404 = already absent) | `PUT merge_requests/:iid` `remove_labels` |
| open draft | `POST repos/:r/pulls` `draft: true`; on 422 an open PR for the branch is returned with `existing: true` | `POST …/merge_requests` with a `Draft:` title; on 409 the open MR for the branch, `existing: true` |
| read description | `GET repos/:r/pulls/:n` | `GET …/merge_requests/:iid` |
| replace description | `PATCH repos/:r/pulls/:n` with `body` | `PUT …/merge_requests/:iid` with `description` |
| issue | `GET repos/:r/issues/:n` | `GET projects/:id/issues/:iid` |
| checks | GraphQL `object(oid).statusCheckRollup.contexts` with `isRequired`, 100 a page | `GET …/merge_requests/:iid`, `…/:iid/pipelines`, `GET projects/:id/pipelines/:id/jobs`, `GET projects/:id` (merge setting), `GET …/repository/commits/:sha` for a merged-results pipeline |
| checks of many | one GraphQL query with up to 20 `object(oid)` | GraphQL `project.mergeRequests(iids).headPipeline` |
| check excerpt | `GET repos/:r/actions/jobs/:id/logs`, else `GET repos/:r/check-runs/:id` | `GET projects/:id/jobs/:id/trace` |

A response without a description field is an error (exit 1), never an empty
description: the publication gate writes back what it read, with only its
Verification section replaced ([what the run
verified](profile.md#what-the-run-verified)). Neither forge offers a
conditional update, so an edit someone saves between the gate's read and its
write, which follow each other directly, is overwritten.

Without `TARGET`, `open_draft` targets the repository's default branch. New
labels get the colour `#ededed`. A label name may not contain a comma (GitLab
takes label lists comma-separated).

GitLab's list costs one extra `diffs` request per open MR, because the MR list
carries no line counts. Very large files may come back from GitLab's `diffs`
with an empty hunk (collapsed); they count as zero lines and cannot carry an
inline comment.

## Tests and fixtures

`tests/lib/forge_test.sh` is the contract. One suite runs against both
forges: it puts `tests/fixtures/forge/fake-cli.sh` on `PATH` as `gh` and
`glab`, and the fake replays recorded responses — no network, no login. Both
fixture sets describe the same invented repository (`example-org/widgets` on
GitHub, `example-group/tools/widgets` on GitLab), so the expected shapes are
written once.

```
tests/fixtures/forge/
  fake-cli.sh          the fake gh / glab
  record.sh            captures a real read-only response
  github/routes        which response answers which request
  github/*.http        responses as `gh api -i` prints them
  gitlab/routes, gitlab/*.http
```

A `routes` line is `[@scenario] METHOD ENDPOINT RESPONSE...`. The endpoint
matches exactly, query string included (`per_page=100&page=1` comes last).
Several responses answer successive calls and the last one repeats: that is
how a rate limit followed by success, or an empty comment list followed by
one carrying our markers, is played. `@scenario` lines win when the test sets
that scenario (`BF_FAKE_SCENARIO`), e.g. the same `PUT` answering differently
for add and remove. A `.stderr` response stands for the CLI failing before
any HTTP exchange. The fake logs each call to `$BF_FAKE_STATE/calls` and keeps
each request body as `body.N.json`, so tests assert what would have been
sent.

### Recording fixtures

1. Capture a real response, read-only, from a public repository:

   ```bash
   tests/fixtures/forge/record.sh github 'repos/OWNER/REPO/pulls/1' /tmp/pr.http
   tests/fixtures/forge/record.sh gitlab 'projects/GROUP%2FPROJECT/merge_requests/1' /tmp/mr.http
   ```

   It only ever sends `GET`. Never record a write; write responses are
   written by hand from the forge's API documentation, as the existing
   `*-created.http` files were.
2. **Anonymize.** Replace every real repository, group, user, email, URL,
   numeric id, SHA and text with invented ones that match the existing
   fixtures. Trim the body to the fields `lib/forge.sh` reads plus a few
   neighbours, so the file stays readable. Nothing from a real employer,
   customer or internal host may ever land here.
3. Save it under `tests/fixtures/forge/<forge>/`, add a `routes` line, and
   assert on it in `tests/lib/forge_test.sh` — for both forges when the
   behaviour is shared.
4. `tests/run.sh lib` must pass under `/bin/bash`.

## Assumptions not verified against a live forge

- `glab api -i` prints the status line and headers before the body, as
  `gh api -i` does, including on error responses. If a response has no status
  line, the library also takes `HTTP nnn` from the CLI's stderr.
- GitLab's `X-Next-Page`, `Link`, `Retry-After` and `RateLimit-Reset` (epoch
  seconds) headers are as documented; the GitLab fixtures were written from
  the documentation, not recorded.
- A GitLab discussion with a position it cannot anchor returns `400`; one it
  accepts but cannot anchor comes back as a non-`DiffNote` note.
- GitHub returns `422` when a draft PR already exists for the branch (and
  also when drafts are not available for the repository; then no existing PR
  is found and the call fails with exit 1).
- The check fixtures were written from the forges' documentation, not
  recorded. `gh api -i` follows the job log's redirect and prints the final
  response; an Actions check run's `databaseId` is its job ID.
- `glab api graphql --input FILE` sends the file as the request body, and
  GitLab's `headPipeline` belongs to `diffHeadSha`, merged-results pipelines
  included.
