Usage: bulletfarm abort RUN [--json]

Abort one active feature, Code Review intake or Manual QA run. Supply the review
bead or workflow ID for Code Review, or the QA run ID for a manual check. The
command stops assigned sessions and previews, and reports any checkout it
retained because its work still needs saving. Repeating an abort is safe.
