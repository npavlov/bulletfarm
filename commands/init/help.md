Set up a new city and its first rig. Run `bulletfarm init` and answer the
prompts. Use `--city DIR` to select the new city's directory and `--rig PATH`
to select the repository. Review the summary and enter yes to create the
city, bind the rig and run preflight. If preflight fails, the city stays in
place so you can correct the reported checks and rerun preflight. Entering no or ending input cancels setup.

The worktree base must be outside the rig. The default branch, worktree
base, forge, repository and run mode are saved per rig in the city's
.gc/bulletfarm.conf. The default harness is in city.toml.

For scripts, pass --yes (alias --non-interactive) or set BULLETFARM_INIT_YES=1.
This prints the summary and applies it without reading stdin. Supply the city
directory, rig path and repository. A flag overrides its environment variable.

  --city DIR           BULLETFARM_CITY_DIR       new city directory
  --rig-path DIR       BULLETFARM_RIG_DIR        Git worktree
  --rig-name NAME      BULLETFARM_RIG            default: repository directory name
  --default-branch B   BULLETFARM_DEFAULT_BRANCH default: origin/HEAD, current branch, or main
  --worktree-base DIR  BULLETFARM_WORKTREE_BASE  default: CITY/worktrees/RIG
  --forge NAME         BULLETFARM_FORGE          github (default) or gitlab
  --repo PATH          BULLETFARM_FORGE_REPO     owner/name or group[/subgroup]/project
  --harness NAME       BULLETFARM_HARNESS        claude (default) or codex
  --mode MODE          BULLETFARM_RUN_MODE       manual (default) or automatic

Example:

  bulletfarm init --yes --city /tmp/demo-city --rig-path ~/src/widget --repo example/widget
