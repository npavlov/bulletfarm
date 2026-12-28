# The rig's bead store and the rig's git repository

Status: accepted. Verified against gc 1.5.1 and bd 1.3.4 (their source at
those tags and a scratch city).

## Context

- **gc keeps a rig's bead store inside the rig**, at `<rig>/.beads`. In gc
  1.5.1 the store directory is the rig path; there is no setting to put it
  elsewhere.
- **gc rewrites that store's files.** When it creates or adopts a store, and
  when it reconciles stores later, gc puts `.beads/config.yaml` into its
  canonical form (`issue_prefix`, `dolt.auto-start`, `export.auto`,
  `backup.enabled`, `gc.endpoint_origin`, `gc.endpoint_status`,
  `types.custom`; comments are dropped), rewrites `metadata.json`, and removes
  `.beads/issues.jsonl`. Bullet Farm adds its own pin, `dolt.auto-commit: on`
  (`lib/beads.sh`).
- **gc creates a declared rig's store on first use.** A city rendered with
  `create.sh --render-only` has no stores, but the first gc command that needs
  the rig store creates it in the rig.
- **`bd init` commits to the rig.** `gc rig add` runs `bd init` in the rig
  without `--stealth`. bd 1.3.4 then stages `.beads/` and `.gitignore` (and
  agent files such as `CLAUDE.md` when present) and commits them as
  "bd init: initialize beads issue tracking" on the rig's current branch,
  unless `git add` fails. gc writes its own `.gitignore` block (`.beads/*`,
  `/.gc/`, `/.claude/`, `/.agents/`) only after that commit.

## What went wrong (bf-upa)

On 2026-12-05 a control-center preview city was rendered with this
repository as its rig (`create.sh --render-only --rig-name demo --rig-path`
pointing at this checkout). When the control center ran gc against that
city, gc created the rig store in this checkout's `.beads/` and rewrote the
tracked `.beads/config.yaml` with the prefix `demo`. The change was committed
with unrelated work and broke `bd create`. Reproduced later on another rig
that tracks its own `.beads/`: `gc rig add` and the auto-commit pin modified
its tracked `config.yaml`. A rig that did not use Beads got the `bd init`
commit instead.

## Decision

1. **Keep a tracked `.beads/` out of the checkout.** gc needs the directory, and
   the project keeps its own Beads files under the same path. A git sparse
   checkout (`/*`, `!/.beads/`) separates them: the project's files stay in
   every commit and are not written to disk, and gc's store takes the
   directory. The rig can then work on the project's main branch, and a run's
   PR goes there with the run's changes only.
   - In the rig's checkout setup also sets
     `sparse.expectFilesOutsideOfPatterns` (git 2.36), before gc creates the
     store. Without it git takes the store's files for changes to the
     project's. Pulls, merges and branch switches then leave the store alone.
   - Every checkout of a run, a unit, Manual QA, the setup scout and
     `profile verify` hides `.beads/` the same way, whatever its commit tracks.
   - What gc and bd add to `.gitignore` goes into `info/exclude` of such a rig
     instead: its `.gitignore` belongs to a branch the project uses.
   - Setup refuses, before it writes anything (exit 2), when git cannot restore
     what it would take away or someone uses it: a `.beads/` with files or
     changes of its own, `core.hooksPath` pointing into it, a sparse checkout the
     operator made, a rig in a subdirectory of its repository, or git older than
     2.36. The way forward is a separate clone that nothing else uses.
   - One case needs the operator: when the project stops tracking `.beads/`, git
     deletes `config.yaml` and `metadata.json` of the store with the next pull
     in the rig's checkout. `preflight` says so beforehand.

   A rig bound earlier on a branch of its own, one without `.beads/`, moves to
   the main branch like this: stop the city, run the commands `preflight` names
   for `rig-beads`, check out the main branch in the rig, then `bulletfarm rig
   remove NAME` and `bulletfarm rig add PATH --default-branch main`, which keeps
   the bead store and moves gc's ignore entries.

   `skip-worktree` alone, considered earlier, hides changes but leaves the
   project's files on disk, where gc would adopt them. A second branch setting,
   with the PR's branch rebuilt from the run's changes, was considered too: it
   needs its own checks, rework and update paths for a head no agent worked on.
2. **Refuse the pack's own repository** as a rig: any worktree or
   subdirectory of the repository the running pack was loaded from (same git
   common directory). Use a scratch repository to try the pack.
3. **Ignore the store locally.** Before `gc rig add`, and also with
   `--render-only`, setup adds `/.beads/` to the rig clone's
   `.git/info/exclude`, which git never tracks and which every linked
   worktree shares. `bd init`'s `git add` then fails and it makes no commit.
   Setup unstages whatever `bd init` staged, keeps what the operator had
   staged, and fails if the rig's `HEAD` moved anyway. In a rig with no
   commits there is no `HEAD` to reset to, so those paths leave the index
   (`git rm --cached -f`: gc has already appended to the staged `.gitignore`,
   and git refuses that removal unless forced; the working tree is untouched).
4. **What setup may change in the rig.** The store under `<rig>/.beads` is
   untracked and ignored, so gc and the pin may write it freely. The rig's
   `.gitignore` gains bd's and gc's ignore blocks and `/.gc/`, `/.claude/`,
   `/.agents/`; these are left as an unstaged working-tree change for the
   operator to commit or keep (rule 1 has the exception). Nothing else in the rig changes, and setup
   makes no commit.
5. **Preflight reports it.** The `rig-beads` check fails while the bound rig
   tracks anything under `.beads/` that is not kept out of its checkout, and
   when the target branch tracks `.beads/` and the rig's checkout is not
   prepared for it: git would write the project's files over the store. Rigs set up before this decision carry
   `bd init`'s commit; untrack `.beads/` there to pass.
6. **The rig store is never the project's Beads database.** `bd init` clones
   the Beads database it finds on the Git origin (`refs/dolt/data`) and in any
   case makes origin the new store's Dolt remote, so agents would work in the
   project's backlog and could push to it. `gc rig add` has no option against
   this. Setup therefore runs it with the origin's address rewritten to an empty
   repository (`url.<empty>.insteadOf` in the environment of that one command,
   and `BD_DOLT_LOCAL_ONLY=true`, which gc 1.5.3 does not pass on); the rig's
   git configuration is not changed. The remote that `bd init` then sets to that
   empty repository is removed. Setup fails if the store still has a remote, and refuses a checkout whose
   `.beads/` already names a shared database (`sync.remote`). The
   `rig-store-remote` check of preflight fails for a store that has a remote:
   cities set up before this decision do, and the check names the command that
   removes it.
7. **Tests keep to scratch directories.** `tests/run.sh` fails any test file
   that changes this repository (`HEAD`, status, tracked or staged content),
   or that leaves the server of a scratch store running.
   `tests/city/rig_store_test.sh` covers the rules above with gc and bd stand-ins,
   and with the real ones under `BF_TEST_PIPELINE_LIVE=1`.

A city rendered with `--render-only` is for checking configuration. Bind it
to a scratch repository, not to a checkout you work in.
