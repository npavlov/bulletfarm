    bulletfarm --rig RIG review-fixes RUN [--json]
    bulletfarm --rig RIG review-fixes RUN --snapshot DIGEST --comment ID [--comment ID ...] [--json]

Read the comments on the run's published PR or MR, then select the IDs to
address. The snapshot digest binds the selection to the revision and comment
text you read. Work returns to the original pipeline and its normal checks.
A Code Review summary brings the findings it lists on one line in full.
