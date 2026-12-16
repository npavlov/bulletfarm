    bulletfarm --city CITY --rig RIG rework RUN --note TEXT [--unit ID ...] [--failing-checks] [--json]

Reopen the same published run and update its existing PR or MR after the
checks pass. A full run returns to its Architect unless specific units are
selected. A direct run returns to Solo. The original mode and Tester setting
still apply.

With --failing-checks the agent also gets the CI checks that fail on the
published revision: each one's name, link and, when the forge offers a log, its
end with credentials removed. The request is refused when no check failed or the
checks cannot be read. `bulletfarm checks RUN` lists them first.
