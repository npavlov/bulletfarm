    bulletfarm --city CITY --rig RIG rework RUN --note TEXT [--light | --unit ID ...] [--criterion TEXT --becomes TEXT ...] [--failing-checks] [--json]

Reopen the same published run and update its existing PR or MR after the
checks pass. A full run returns to its Architect unless specific units are
selected or --light is given. A direct run returns to Solo. The original mode
and Tester setting still apply.

With --light one agent, Solo, makes the change on the run branch of a full run:
no Architect, no design review, no units. The profile checks, the final checks
and the publication gate run as always. Use it for a small change the design
already covers, such as findings of a Code Review. Leave it out, and take the
full round, when the change

- needs a new or a different unit, or work by several specialists;
- changes an interface or data shape the design settles;
- needs a decision the design does not contain, or makes design.md wrong;
- needs an independent review of the design or an independent Tester.

One agent does not edit design.md and stops for you when it meets one of these.

With --criterion and --becomes the note changes an acceptance criterion: give
the text `bulletfarm show RUN` prints and the new one, and repeat the pair for
each. The spec and design.md keep the original; criteria-changes.md in the spec
folder records both, and the agents, the Tester and the final gate use the new text.

With --failing-checks the agent also gets the CI checks that fail on the
published revision: each one's name, link and, when the forge offers a log, its
end with credentials removed. The request is refused when no check failed or the
checks cannot be read. `bulletfarm checks RUN` lists them first.

`bulletfarm review-fixes RUN` sends chosen review comments and findings.
