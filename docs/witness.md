# Code Review

Reviewers inspect a proposed change at its recorded head commit. The cheap-tier
triage reviewer uses the change summary, changed paths, confirmed profile
surfaces and relevant project rules to select lanes. Surface names and globs
come from the rig's confirmed profile; the copy the change carries may be
older or edited and is reviewed like any other file. The same service or manual surface can need different
lanes depending on what changed.

| Lane ID | Select it when the change affects | What the reviewer checks |
|---|---|---|
| `correctness` | Runtime behavior, contracts, or logic whose effect needs tracing; always selected when the change touches a contract between components | Inputs, boundary conditions, error paths and observable output against the documented contract and existing callers. For each contract between components, both ends: what the receiver answers for every outcome (invalid input, unknown type, conflict, failed dependency, fallback branch) and whether the sender's retry or give-up handling of that answer is right. |
| `tests` | An observable behavior, acceptance criterion, or test's ability to detect a regression | Which affected behavior the existing tests exercise, reliability of fixtures and assertions, and a concrete regression a proposed test would catch. |
| `security` | A trust boundary, access decision, handling of sensitive data, or use of untrusted input | Permissions, validation and disclosure in the changed code. Trace the relevant input and protective check, and suggest a defensive correction. |
| `concurrency-data` | Shared state, retries, parallel work, or a multistep write | Ordering, ownership, transaction boundaries, idempotency under the sender's retry policy, recovery and consistency after an interruption. |
| `migrations-schema` | Persistent representation, schema, migration, or a serialized field shared across versions | Compatibility with existing data and readers, upgrade sequencing, evidence that a partially upgraded installation remains usable, and where each stated invariant of stored data is enforced. |
| `docs` | Operator instructions, examples, user-visible wording, or a contract described to users | Accuracy of the procedure, names, defaults and examples against the implementation and its intended audience. |
| `dependencies` | A dependency, its source or version constraints, or how it is built and packaged | Compatibility with supported environments, consistency of manifests and recorded resolution, and changes to installation or runtime requirements. |

Triage records a rationale for the selected lanes in the assignment. It
also lists in `contracts` every message or API contract between separately
running components that the change touches: a producer or consumer added
or changed, a new message or request type, or a change to how either end
answers or handles a failure. Each entry names its kind, both ends and the
change; triage looks for the end the diff does not change. A non-empty list
requires the `correctness` lane, and the triage check refuses a receipt
without it. Every lane reads its reason and the contracts list from
`triage.json`; a reason is a starting point, not the limit of the lane's
scope. This keeps a receiver's error answer and the sender's retry decision
in one reviewer's view: a failure that cannot succeed on retry but is
answered as temporary, for example, repeats until the sender's limit.

For a small, straightforward change, choose the single lane that can check
its whole effect on the cheap tier. An isolated copy edit usually needs only
`docs`. An ordinary behavior change may need `correctness` and `tests` on
the standard tier. A small authorization or migration change can still
merit strong reviewers. Choose the strong tier before dispatch when the
evidence indicates a material risk to access, data integrity or backwards
compatibility. Retries use the original tier. The city's provider mapping
selects the actual model. Selecting `security` routes that lane to the dedicated
Security Reviewer pool at the same selected tier. This role is independent of
the change author and any Bullet Farm implementation agent, including when the
PR or MR was created outside Bullet Farm. Its receipt names the exact head,
changed location, concrete security impact and severity.

Each lane receives the pinned change, applicable rig rules and review
scope. Findings identify changed code or documentation, a concrete impact and
its severity. Cosmetic preferences, style nits and unsupported speculation are
not actionable findings. Reviewers record findings for the gate. The order's
posting mode controls what the gate sends to the forge.

## Review workflow

The sweep attaches `bulletfarm-review` to one intake bead per attempt. The
triage worker prepares inputs in the city's private
`.gc/bulletfarm/reviews/RIG/INTAKE/` directory. Its isolated Git repository
fetches the forge's PR or MR head ref, verifies the immutable SHA and
checks out that commit detached. The helper compares the forge head before
and after collecting the file list and diff. It installs the inputs
together under `inputs/` with write permissions removed. `inputs/checks.json`
is the project's CI results for that head, read once when the inputs are
prepared ([check results](forge.md#check-results)), with `read_at`. Reviewers
use them as evidence: a failing check is context and not automatically a
finding. A review does not wait for the CI, and results that cannot be read
are recorded as `unknown` with the reason instead of failing the review. `inputs/target` is the
branch the change targets: reviewers get the rig's rules from it, so a change
that edits `AGENTS.md`, `REVIEW.md` or another rule file cannot instruct its own
reviewers. The edited file is reviewed as content and governs reviews once it is
merged. The rig checkout
and its branches are untouched.

The triage check validates `triage.json`, chooses the matching fixed-tier
pool and cooks `bulletfarm-review-lanes` with the selected lanes enabled.
Gas City compiles only those steps and can schedule them in parallel. It
attaches their workflow root as a blocking dependency of the independent
final reviewer. Every step names the review bead in `bf.review_id`, and its
usage is attributed to that review run by lane or phase (see `guzzoline.md`).
Reviewers write `findings/LANE.json` outside the read-only input directory.
The checker binds each receipt to its lane and head and records its digest
on the intake. An empty findings array is a completed review.

A review step has one attempt, so one that fails ends the review: a blocked
receipt, an invalid one, or a gate that refused. The steps of each workflow
form one gc scope (`gc.on_fail = "abort_scope"`), so gc skips the steps no
session has started, and a failed lane's check also fails the final review
that waited for the lanes. No further session starts; a lane already at work
finishes its turn. A check that is about to exceed its timeout stops the review
the same way before gc ends it. A short outage of the bead store, or of the
forge while the publication check reads the discussions, is waited out first;
nothing already posted is sent again. The gate records the reason on the intake as
`bf.review_failure`, and the panel, `bulletfarm show` and MCP `get_run` show it
(`failureReason`) with the review's state, **Failed**.

The final reviewer runs on the standard tier. It independently checks each
candidate against the pinned source or the saved diff, examines the
human discussions and groups reports of the same cause. Its `final.json`
accounts for every specialist candidate and records the reason for each
confirmation, dismissal or existing discussion. A reference to an existing
discussion must identify an entry in the saved snapshot. Each confirmed
group cites an actual line of source or diff that the gate can check.

Severity describes impact. Confidence describes the strength of the
independent evidence. Only high-confidence groups at medium, high or
critical severity qualify for publication. Medium- and low-confidence
groups remain in the audit receipt. Agreement among specialists alone
does not increase confidence. The final reviewer records its decisions
locally. The final gate writes `handoff.json` using
`agents/review-final/handoff.schema.json`; it contains only qualifying verified
findings and is the sole review result for routine downstream agent context.
The full candidate set, repeated unsupported claims and low-impact decisions
remain available in `final.json` for audit, not in that handoff or operator
summary. The publication check verifies the specialist receipts, the
digest of the approved final receipt, the derived handoff and the cited evidence
again. It sorts approved groups by severity and location, posts up to the inline
comment cap (5 unless the order sets `max_inline_comments`) and lists the rest in
the summary, one line each: severity, `file:line` and claim. `report.json`
remains in the review workspace in both modes. Its `findings` list has every
posted or listed finding in full, which is what the panel, `bulletfarm show` and
MCP `get_run` show.

In post mode the gate refreshes the human discussion snapshot and stops
if it changed since verification. It then passes the expected head to the
forge adapter, posts with stable per-head comment keys and rechecks the head
before applying
the order's reviewed label. The gate's forge CLI needs a login available
to the check process. Gas City runs exec checks with the city directory
as HOME. Configure that city's CLI login for the repository's forge when
post mode is enabled. Report mode records the result locally.

## A review after an earlier one

When the operator reviews a change again after its head moved (`--force`,
**Review again…**), the new review builds on the latest finished one instead of
starting over. `checkout.sh` compares the two heads (`previous.rb`) and records
what the review covers in `inputs/scope.json`:

- **The changes since.** `inputs/previous/changes.patch` is the diff between the
  two heads without what the target branch brought in, `changes.json` its
  paths, and `findings.json` the findings the earlier review's gate verified.
  Triage selects lanes for what changed. Reviewers examine those changes with
  their callers and recheck the earlier findings. `inputs/diff.patch` still has
  the whole diff, and findings are placed on its lines.
- **The whole change**, as a first review, when the target branch changed a file
  of the change in between, when the branch was rebased and its diff changed,
  when a file that changed has no text diff at the forge (a binary file), or
  when the earlier review's files are gone or do not match its record. The
  reason is recorded. `--full` (**Review the whole change**, MCP `full`) asks for
  it. Another review of the same head is always a full one.

The earlier findings are candidates of the final review (`earlier:1`, …), so
its check refuses a receipt that leaves one undecided. Each is `confirmed` again
when it remains, at its current line; `dismissed` when it never was a defect;
or `fixed`, which has to cite an added or removed line of `changes.patch`. Only
those findings are handed over: not the earlier verdict, nor candidates that
review dismissed, so nothing tells a reviewer that the rest is right.

The gate does not post a finding again that is still open. The final review's
checked decision on `earlier:N` says which earlier finding one continues, and
`report.json` of that review has the key its thread was posted with
(`inputs/followed.json`). In post mode the gate reads those threads from the forge
([own threads](forge.md#bullet-farms-own-threads)):

| The finding's thread | What the gate does |
|---|---|
| open, also when it is outdated | Nothing is posted and no inline place is taken. The summary counts it as still open. |
| resolved by a person | Nothing is posted. The summary says how many, and they count neither as findings nor for the verdict. |
| resolved by GitLab because a push changed the line | The gate opens the thread again. |
| none: the finding was one line of the summary, the earlier review was report-only, or the comment was deleted | It is posted as any other finding: inline while there is a place, else on one line. |

A finding that was fixed and returns later is a new one. A full review does not
decide on the earlier findings. There, a finding on the very line where an earlier
one now stands gets no second comment, whatever the state of that thread, but one
line in the summary, because it may be another defect. On a line that changed it is
posted as new. Another review of the same head does not look for earlier threads.

The panel, `bulletfarm show` and MCP `get_run` say what a review covers, and
its summary names the earlier head. They also show which findings are new, still
open or resolved by a person (`followUp`), and which earlier ones are fixed
(`fixedFindings`).

## Address selected findings and comments

For a published pipeline run, `bulletfarm review-fixes RUN` lists the comments on
its PR or MR and the verified findings of the finished Code Reviews of its
published revision, whether the review posted them or only recorded them. Each has
a stable ID (a finding's is `REVIEW:N`), and the result has a snapshot digest. To
send some of them to the original pipeline, run:

    bulletfarm review-fixes RUN --snapshot DIGEST --finding REVIEW:N --comment ID --light --note TEXT

The run's Draft & feedback tab and the MCP tools `list_review_feedback` and
`apply_review_feedback` provide the same selection; a review's Findings tab leads
there. When the change head, the discussion or the reviews change, read them again
to confirm the selection. Findings of a review of another revision are refused:
review the published one again.

`--light` gives the work to one agent on the run branch;
[when to choose a full round](design.md#one-agent-or-a-full-round) says when it is
the wrong choice. The note can also
[change an acceptance criterion](design.md#change-an-acceptance-criterion).

The operator's selection is retained with the rework request. The agent
receives each selected finding in full: file and line, impact, evidence and
suggested fix. Of the comments it receives only the selected text, author and location;
for a Code Review summary also the findings it lists on one line, in full, from the
record of the review that posted it;
unselected review audit material is never added as automatic rework context. The regular
pipeline checks govern the update to the original draft. The fix request
does not reply to or resolve forge discussions.
