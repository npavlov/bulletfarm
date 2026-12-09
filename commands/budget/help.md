Usage: bulletfarm budget [show [RUN] | set run|day|review TOKENS [RUN] | inherit RUN] [--json]

The city run limit applies to each run unless it has an override. Day covers all
observations for the UTC day; review, the Code Review budget, covers only that
day's reviews. Its former identifier is still accepted (set run|day|witness),
and --json names it witness. A limit
of zero disables the selected budget. Inherit restores the city's run limit.
