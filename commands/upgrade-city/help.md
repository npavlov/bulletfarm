Move a city to the installed Bullet Farm pack, then run preflight.

    bulletfarm --city CITY upgrade-city [--check] [--force] [--json]

Run it after upgrading Bullet Farm, for each city, with the installed
`bulletfarm` (through `gc bulletfarm` it is the city's own pack). It:

1. points `source` under [imports.bulletfarm] in the city's pack.toml at the
   installation's path that upgrades keep (a checkout: at the checkout);
2. points the gate scripts of earlier runs, in .gc/bulletfarm, at it too,
   and has gates look for programs on the PATH of the shell you run it in, then
   where they looked before;
3. turns off gc's order mol-dog-stale-db, which runs a model session every
   four hours; the pack's order dolt-cleanup does its work without one. A
   city.toml with its own [orders] table is left alone and named instead;
4. has a running city reload its configuration;
5. runs preflight for each rig of the city (or the one --rig names).

--check changes nothing. It prints which pack the city names and the one
installed, and exits 1 when the city needs the move.

While a run is in flight the verb refuses and names it: agents whose pack
changes are restarted, so the attempt they are on is lost, and a gate that is
checking work can fail half-way. Let the run finish or abort it, or pass
--force to accept that. When the city's pack is already gone nothing in the
city works, so the verb does not refuse; the runs it names afterwards go on
with the installed version, and a step that failed meanwhile continues with
resume.

--json prints {"city", "packState" (current, pinned, missing or none),
"source", "version", "installed", "installedVersion", "activeRuns"}, and after a move
also {"changes", "next", "ready", "checks" (the failed preflight checks)}.

Exit codes: 0 done and ready (--check: nothing to move); 1 refused, or a
preflight check failed (--check: the city needs the move); 2 could not run.
