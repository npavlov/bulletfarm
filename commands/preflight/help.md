Check that this machine and city are ready for a Bullet Farm run.

Checks: gc and bd versions; the Bullet Farm pack the city names (city-pack:
it fails when the pack is gone, and then nothing else can be checked; a city
that names one version's own directory passes with a warning, and fails
doctor; upgrade-city fixes both); the tier table (a model and a reasoning effort
per tier) and every agent's tier; the default harness CLI and Claude Code
authentication; the rig binding; the model and effort each role starts with
(one "role" line per role, then the effort check); that Claude Code agents
start without your own settings, plugins, MCP servers and account connectors
(part of the tiers check); both bead stores
(durability pin and a read); the rig's project profile is confirmed, and the
target branch carries it (profile-branch, which fetches that branch), since
dispatch refuses a run otherwise; gates find the programs the profile's checks
need (gate-programs); the worktree base is writable; the forge CLI (gh or glab) is logged in for the
rig's remote.

profile-paths warns when a command of the profile names a path of this machine,
which the committed file publishes and which fails elsewhere. It never fails.

Two lines appear only when they apply, and do not fail preflight:
city-location, for a city under a temporary directory, and idle-cost, when
gc's order mol-dog-stale-db is on and starts a model session every four hours.

For Claude Code, agent-access names a login, provider or proxy kept in your own
settings, which agents do not load, and qa-browser says whether AI Manual QA can
run browser scenarios. Neither fails preflight. Two checks do:

- claude-trust: Claude Code trusts the rig's folder. An agent exits at the
  question. Only you can answer it: the line names the command to run once.
- agent-rules: agents load no instruction file, plugin or MCP server from
  outside the rig, such as ~/.claude/CLAUDE.md. Claude Code is started for a
  moment to ask it; no model is called. upgrade-city writes the settings.

tier-defaults appears when the city maps a tier to another model or effort than
the pack does. It says which are earlier defaults and which are your own choice,
and never fails.

Each FAIL line says what is wrong, then, after "; ", how to fix it.

Flags: --city DIR, --rig NAME|PATH, and --json for one JSON object on stdout:
{"city", "ready", "checks": [{"name", "ok", "detail", "fix"}], "roles":
[{"role", "harness", "tier", "model", "effort", "override"}]}. "detail" says
what the check found; "fix" says how to fix a failed check and is empty for
one that passed. --setup leaves out the profile check: setup runs preflight
before the profile is drafted.

Each final check the confirmed profile declares (`[final_checks.NAME]`, for
example integration or contract tests that need a container runtime) gets a
`final_checks.NAME` line. Its prerequisite commands run from the rig checkout
in the environment of a gate (HOME is the city, no terminal, PATH is the one in
the city's .gc/bulletfarm/gate-path, only TMPDIR, GC_* and BEADS_* pass). A required check whose prerequisites fail fails
preflight, because the final gate would stop before publishing; an advisory
one passes and says the gate will record it as skipped.

Exit codes: 0 ready; 1 a check failed (see the FAIL lines, or "ok": false);
2 preflight could not run (bad usage, or the city cannot be found).
