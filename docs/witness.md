# Witness reviewers

Witness reviews a proposed change at its recorded head commit. The cheap-tier
triage reviewer uses the change summary, changed paths, confirmed profile
surfaces and relevant project rules to select lanes. Surface names and globs
come from the rig. The same service or manual surface can need different
lanes depending on what changed.

| Lane ID | Select it when the change affects | What the reviewer checks |
|---|---|---|
| `correctness` | Runtime behavior, contracts, or logic whose effect needs tracing | Inputs, boundary conditions, error paths and observable output against the documented contract and existing callers. |
| `tests` | An observable behavior, acceptance criterion, or test's ability to detect a regression | Which affected behavior the existing tests exercise, reliability of fixtures and assertions, and a concrete regression a proposed test would catch. |
| `security` | A trust boundary, access decision, handling of sensitive data, or use of untrusted input | Permissions, validation and disclosure in the changed code. Trace the relevant input and protective check, and suggest a defensive correction. |
| `concurrency-data` | Shared state, retries, parallel work, or a multistep write | Ordering, ownership, transaction boundaries, idempotency, recovery and consistency after an interruption. |
| `migrations-schema` | Persistent representation, schema, migration, or a serialized field shared across versions | Compatibility with existing data and readers, upgrade sequencing and evidence that a partially upgraded installation remains usable. |
| `docs` | Operator instructions, examples, user-visible wording, or a contract described to users | Accuracy of the procedure, names, defaults and examples against the implementation and its intended audience. |
| `dependencies` | A dependency, its source or version constraints, or how it is built and packaged | Compatibility with supported environments, consistency of manifests and recorded resolution, and changes to installation or runtime requirements. |

Triage records a rationale for the selected lanes in the assignment. For a
small, straightforward change, choose the single lane that can check its
whole effect on the cheap tier. An isolated copy edit usually needs only
`docs`. An ordinary behavior change may need `correctness` and `tests` on
the standard tier. A small authorization or migration change can still
merit strong reviewers. Choose the strong tier before dispatch when the
evidence indicates a material risk to access, data integrity or backwards
compatibility. Retries use the original tier. The city's provider mapping
selects the actual model.

Each lane receives the pinned change, applicable rig rules and review
scope. Findings identify changed code or documentation and explain a
specific consequence. Reviewers record findings for the gate. The order's
posting mode controls what the gate sends to the forge.

## Review workflow

The sweep attaches `bulletfarm-review` to one intake bead per attempt. The
triage worker prepares inputs in the city's private
`.gc/bulletfarm/reviews/RIG/INTAKE/` directory. Its isolated Git repository
fetches the forge's PR or MR head ref, verifies the immutable SHA and
checks out that commit detached. The helper compares the forge head before
and after collecting the file list and diff. It installs the three inputs
together under `inputs/` with write permissions removed. The rig checkout
and its branches are untouched.

The triage check validates `triage.json`, chooses the matching fixed-tier
pool and cooks `bulletfarm-review-lanes` with the selected lanes enabled.
Gas City compiles only those steps and can schedule them in parallel. It
attaches their workflow root as a blocking dependency of the publication
iteration. All steps attribute usage to the initial review convoy.
Reviewers write `findings/LANE.json` outside the read-only input directory.
The checker binds each receipt to its lane and head and records its digest
on the intake. An empty findings array is a completed review. A blocked
receipt fails the attempt with its stated reason and uses no retry.

The publication check requires a successful lane workflow and the exact
checked receipts. It discards low-severity findings and merges duplicate
claims at the same file, side and line, retaining the highest severity.
Findings are ordered by severity and location. The inline comment cap
limits individually posted comments. The summary includes overflow
findings. `report.json` remains in the review workspace in both modes.

In post mode the gate passes the expected head to the forge adapter, posts
with stable per-head comment keys and rechecks the head before applying
the order's reviewed label. The gate's forge CLI needs a login available
to the check process. Gas City runs exec checks with the city directory
as HOME. Configure that city's CLI login for the repository's forge when
post mode is enabled. Report mode records the result locally.
