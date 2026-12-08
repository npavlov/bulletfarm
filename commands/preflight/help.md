Check that this machine and city are ready for a Bullet Farm run.

Checks: gc and bd versions; the tier table and every agent's tier; the
default harness CLI and Claude Code authentication; the rig binding; both bead stores (durability pin and a
read); the rig's project profile is confirmed; the worktree base is writable;
the forge CLI (gh or glab) is logged in for the rig's remote.

Flags: --city DIR, --rig NAME|PATH, and --json for one JSON object on stdout:
{"city", "ready", "checks": [{"name", "ok", "detail"}]}. --setup leaves out
the profile check: setup runs preflight before the profile is drafted.

Exit codes: 0 ready; 1 a check failed (see the FAIL lines, or "ok": false);
2 preflight could not run (bad usage, or the city cannot be found).
