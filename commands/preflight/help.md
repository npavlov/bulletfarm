Check that this machine and city are ready for a Bullet Farm run.

Checks: gc and bd versions; the tier table (a model and a reasoning effort
per tier) and every agent's tier; the default harness CLI and Claude Code
authentication; the rig binding; the model and effort each role starts with
(one "role" line per role, then the effort check, which also fails when your
Claude Code user settings set env.CLAUDE_CODE_EFFORT_LEVEL); both bead stores
(durability pin and a read); the rig's project profile is confirmed; the
worktree base is writable; the forge CLI (gh or glab) is logged in for the
rig's remote.

Flags: --city DIR, --rig NAME|PATH, and --json for one JSON object on stdout:
{"city", "ready", "checks": [{"name", "ok", "detail"}], "roles": [{"role",
"harness", "tier", "model", "effort", "override"}]}. --setup leaves out the
profile check: setup runs preflight before the profile is drafted.

Exit codes: 0 ready; 1 a check failed (see the FAIL lines, or "ok": false);
2 preflight could not run (bad usage, or the city cannot be found).
