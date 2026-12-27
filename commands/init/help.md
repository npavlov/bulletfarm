Set up a new city and its first rig. Run `bulletfarm init` and answer the
prompts. Use `--city DIR` to select the new city's directory and `--rig PATH`
to select the repository. Review the summary and enter yes to create the
city, bind the rig and run preflight. If preflight fails, the city stays in
place so you can correct the reported checks and rerun preflight. If setup
stops before the rig is bound, correct what it reports and run the same
command again: it starts the unfinished city over. Entering no or ending
input cancels setup.

A city or worktree base under a temporary directory (/tmp, TMPDIR) is refused,
because the system empties it and a lost city takes its settings, automations
and unpublished work with it. --allow-temporary (or
BULLETFARM_ALLOW_TEMPORARY=1) accepts one for a trial.

Claude Code asks once whether you trust a repository's folder, and agents exit at
that question. The summary says when it is still open and names the command to
run once; setup never answers it for you, and preflight fails until you did.

gc keeps the rig's bead store in <rig>/.beads and rewrites it. Setup ignores that
directory in the rig's .git/info/exclude and makes no commit; the rig's
.gitignore gains gc's entries, uncommitted. The rig must not be the Bullet Farm
repository itself.

A project that tracks its own .beads/ in git needs a separate clone as the rig:
setup keeps those files in git and out of that checkout (a sparse checkout,
git 2.36 or later), so runs start from the project's main branch and their PRs
go there. A checkout whose .beads/ is in use is refused. See
docs/decisions/rig-store.md.

The rig and the city need different names: gc starts no agent for a rig named
like its city. Pass --city-name or --rig-name when both directories have the
same name.

A project that shares its own Beads database through its Git origin is not
touched: the rig gets a separate store with no remote. A checkout that already
holds the project's own database is refused; bind a separate clone.

The worktree base must be outside the rig. The default branch, worktree
base, forge, host, repository and run mode are saved per rig in the city's
.gc/bulletfarm.conf. The default harness is in city.toml.

For scripts, pass --yes (alias --non-interactive) or set BULLETFARM_INIT_YES=1.
This prints the summary and applies it without reading stdin. Supply the city
directory and rig path. The forge host and repository default to the rig's
origin. Supply --repo when origin has no usable repository path. A flag overrides its environment variable.

  --city DIR           BULLETFARM_CITY_DIR       new city directory
  --city-name NAME     BULLETFARM_CITY_NAME      default: the city directory's name
  --rig-path DIR       BULLETFARM_RIG_DIR        Git worktree
  --rig-name NAME      BULLETFARM_RIG            default: repository directory name
  --default-branch B   BULLETFARM_DEFAULT_BRANCH default: origin/HEAD, current branch, or main
  --worktree-base DIR  BULLETFARM_WORKTREE_BASE  default: CITY/worktrees/RIG
  --forge NAME         BULLETFARM_FORGE          github (default) or gitlab
  --host HOST          BULLETFARM_FORGE_HOST     API hostname (for a self-hosted forge)
  --repo PATH          BULLETFARM_FORGE_REPO     owner/name or group[/subgroup]/project
  --harness NAME       BULLETFARM_HARNESS        claude (default) or codex
  --mode MODE          BULLETFARM_RUN_MODE       manual (default) or automatic

Example:

  bulletfarm init --yes --city ~/cities/widget --rig-path ~/src/widget --repo example/widget
