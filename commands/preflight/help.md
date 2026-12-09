Check that this machine and city are ready for a Bullet Farm run.

Checks: gc and bd versions; the tier table (a model and a reasoning effort
per tier) and every agent's tier; the default harness CLI and Claude Code
authentication; the rig binding; the model and effort each role starts with
(one "role" line per role, then the effort check, which also fails when your
Claude Code user settings set env.CLAUDE_CODE_EFFORT_LEVEL); both bead stores
(durability pin and a read); the rig's project profile is confirmed; the
worktree base is writable; the forge CLI (gh or glab) is logged in for the
rig's remote.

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
in the environment gc gives a gate (HOME is the city, no terminal, only PATH,
TMPDIR, GC_* and BEADS_*). A required check whose prerequisites fail fails
preflight, because the final gate would stop before publishing; an advisory
one passes and says the gate will record it as skipped.

Exit codes: 0 ready; 1 a check failed (see the FAIL lines, or "ok": false);
2 preflight could not run (bad usage, or the city cannot be found).
