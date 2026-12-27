    bulletfarm --rig RIG review-fixes RUN [--json]
    bulletfarm --rig RIG review-fixes RUN --snapshot DIGEST [--comment ID ...] [--finding ID ...] [--note TEXT]
        [--light] [--criterion TEXT --becomes TEXT ...] [--json]

Read the comments on the run's published PR or MR and the verified findings of
the Code Reviews of that revision, posted to the forge or only recorded, then
select the IDs to address. The snapshot digest binds the selection to the
revision, comments and findings you read; a selection made for another revision
is refused. The agent gets each finding in full: file and line, impact, evidence
and suggested fix. A Code Review summary brings the findings it lists on one
line in full. --note adds a short note of your own.

Work returns to the original pipeline and its normal checks, and updates the
same PR or MR. With --light one agent does it on the run branch, with no
Architect and no design review: the usual choice for findings that need a small
change. When a finding needs another design, new units or a changed interface,
leave --light out. `bulletfarm rework --help` says more about that choice and
about --criterion and --becomes, which record a changed acceptance criterion.
