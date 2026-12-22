Move a city to the installed Bullet Farm pack, then run preflight.

    bulletfarm --city CITY upgrade-city [--check] [--force] [--apply-tiers] [--json]

Run it after upgrading Bullet Farm, for each city, with the installed
`bulletfarm` (through `gc bulletfarm` it is the city's own pack). It:

1. points `source` under [imports.bulletfarm] in the city's pack.toml at the
   installation's path that upgrades keep (a checkout: at the checkout);
2. points the gate scripts of earlier runs, in .gc/bulletfarm, at it too,
   and has gates look for programs on the PATH of the shell you run it in, then
   where they looked before;
3. turns off gc's own orders the city has no use for, among them
   mol-dog-stale-db, which runs a model session every four hours (the reasons
   are written next to them in city.toml). A city.toml with its own [orders]
   table is left alone and named instead;
4. writes the settings of the city's Claude Code agents,
   .claude/settings.json: no instruction files from outside the rig, no tools
   that no role uses. Your own keys in it stay;
5. has a running city reload its configuration;
6. runs preflight for each rig of the city (or the one --rig names).

--check changes nothing. It prints which pack the city names and the one
installed, and exits 1 when the city needs the move. It also names each model
tier that differs from the installed pack's defaults.

The city's providers.toml keeps its model tiers. --apply-tiers moves those that
still have a default of an earlier version to the current one; tiers you chose
yourself are never changed. Sessions that start later use the new models.

While a run is in flight the verb refuses and names it: agents whose pack
changes are restarted, so the attempt they are on is lost, and a gate that is
checking work can fail half-way. Let the run finish or abort it, or pass
--force to accept that. When the city's pack is already gone nothing in the
city works, so the verb does not refuse; the runs it names afterwards go on
with the installed version, and a step that failed meanwhile continues with
resume.

--json prints {"city", "packState" (current, pinned, missing or none),
"source", "version", "installed", "installedVersion", "activeRuns", "tiers" (those
that differ: harness, tier, model, effort, defaultModel, defaultEffort, own)}, and after a move
also {"changes", "next", "ready", "checks" (the failed preflight checks)}.

Exit codes: 0 done and ready (--check: nothing to move); 1 refused, or a
preflight check failed (--check: the city needs the move); 2 could not run.
