import { useEffect, useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import {
  Banner, Button, Checkbox, ConfirmDialog, EmptyState, Field, KeyValue, Link, Loader, Mono, Panel, Stack, Text, TextField, useToast,
} from "../design-system";
import { CriteriaFields, ReworkRoundChoice } from "./ReworkScope";
import { criteriaChanges, type CriteriaEdits, type ReworkRound } from "./reworkScopeData";
import { postJson, runPath, runRequest } from "./runApi";
import { humanize, shortSha } from "./runWords";

type Feedback = components["schemas"]["ReviewFeedback"];
type Comment = Feedback["comments"][number];
type Finding = Feedback["findings"][number];

function where(comment: Comment): string {
  return [comment.author, [comment.path, comment.line].filter(Boolean).join(":"), comment.resolved && "Resolved", comment.outdated && "Outdated"]
    .filter(Boolean).join(" · ");
}

function whereFound(finding: Finding): string {
  return [humanize(finding.severity), [finding.path, finding.line].filter(Boolean).join(":"), finding.posted ? "Posted to the forge" : "Only recorded here"]
    .filter(Boolean).join(" · ");
}

/** "2 findings and one comment" */
function chosenWords(findings: number, comments: number): string {
  const words = (count: number, noun: string) => count === 0 ? "" : count === 1 ? `one ${noun}` : `${count} ${noun}s`;
  return [words(findings, "finding"), words(comments, "comment")].filter(Boolean).join(" and ");
}

const capital = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

/**
 * The published draft with what reviewers said about it, read when the tab opens: the comments on
 * the forge and the verified findings of its Code Reviews. The Draft & feedback tab.
 */
export function ReviewFeedback({ run, title = run, full = false, criteria = [], onStarted }: {
  run: string;
  title?: string;
  /** Full flow: one agent or the full round can take the work. */
  full?: boolean;
  /** The run's acceptance criteria, for changing one with the note. */
  criteria?: components["schemas"]["RunCriterion"][];
  onStarted(): void;
}) {
  const toast = useToast();
  const [review, setReview] = useState<Feedback>();
  const [selected, setSelected] = useState<string[]>([]);
  const [note, setNote] = useState("");
  const [round, setRound] = useState<ReworkRound>("light");
  const [edits, setEdits] = useState<CriteriaEdits>({});
  const [error, setError] = useState<Problem>();
  const [busy, setBusy] = useState(false);
  const [reading, setReading] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [dialogError, setDialogError] = useState<Problem>();
  const [revision, setRevision] = useState(0);
  const route = runPath(run, "review-feedback");

  useEffect(() => {
    const controller = new AbortController();
    setError(undefined);
    runRequest<Feedback>(route, { signal: controller.signal })
      // Feedback read again keeps the choices that are still there.
      .then(body => {
        if (controller.signal.aborted) return;
        setReview(body);
        setSelected(current => current.filter(id => [...body.comments, ...(body.findings ?? [])].some(item => item.id === id)));
        setReading(false);
      })
      .catch((e: Error) => { if (!controller.signal.aborted && e.name !== "AbortError") { setError(problem(e, "Could not read the review feedback.")); setReading(false); } });
    return () => controller.abort();
  }, [route, revision]);

  // A comment added or edited since the read makes the selection stale: the server refuses it until the feedback is read again.
  function readAgain() {
    setConfirming(false);
    setDialogError(undefined);
    setReading(true);
    setRevision(v => v + 1);
  }

  const findings = review?.findings ?? [];
  // A comment a review posted for a finding is that finding: it is offered once.
  const comments = review?.comments.filter(comment => !findings.some(finding => finding.id === comment.findingId)) ?? [];
  const chosenFindings = findings.filter(finding => selected.includes(finding.id));
  const chosenComments = comments.filter(comment => selected.includes(comment.id));
  const chosen = chosenWords(chosenFindings.length, chosenComments.length);
  const changes = criteriaChanges(edits);

  async function apply() {
    if (!review || !chosen) return;
    if (!changes) {
      setDialogError({ message: "Enter a new text for each criterion you change." });
      return;
    }
    setBusy(true);
    setDialogError(undefined);
    try {
      await runRequest(route, postJson({
        snapshot: review.snapshot, comments: chosenComments.map(comment => comment.id),
        ...(chosenFindings.length ? { findings: chosenFindings.map(finding => finding.id) } : {}),
        ...(note.trim() ? { note: note.trim() } : {}),
        ...(full && round === "light" ? { light: true } : {}),
        ...(changes.length ? { criteria: changes } : {}),
      }));
      toast.show("ok", `${capital(chosen)} sent to rework for ${title}.`);
      setConfirming(false);
      onStarted();
    } catch (e) {
      setDialogError(problem(e, "Could not send the selected feedback to rework."));
    } finally {
      setBusy(false);
    }
  }

  const choice = (id: string, label: string, hint: string) => <Checkbox key={id} label={label} hint={hint}
    checked={selected.includes(id)} disabled={busy || reading}
    onChange={checked => setSelected(current => checked ? [...current, id] : current.filter(other => other !== id))} />;
  const reviews = [...new Set(findings.map(finding => finding.reviewId))];

  return <Panel title="Draft & feedback" actions={review && <>
    <Button size="sm" disabled={busy} loading={reading} onClick={readAgain}>Read feedback again</Button>
    {comments.length + findings.length > 0 && <Button size="sm" disabled={busy || reading || !chosen}
      onClick={() => { setDialogError(undefined); setConfirming(true); }}>Send selected to rework…</Button>}
  </>}><Stack>
    {error && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Retry</Button>}>{error.message}</Banner>}
    {!review && !error && <Loader label="Reading review feedback" />}
    {review && <>
      <KeyValue items={[
        { label: "Draft", value: <Link href={review.changeUrl}>{review.changeUrl}</Link> },
        { label: "Revision", value: <Mono>{shortSha(review.headSha)}</Mono>, data: true },
      ]} />
      {comments.length + findings.length === 0
        ? <EmptyState title="No feedback" headingLevel={3}>Comments on the draft and the verified findings of a Code Review of this revision appear here, ready to send to rework.</EmptyState>
        : <>
          <Text variant="muted">Choose what the run should address. Only the chosen comments and findings go to rework.</Text>
          {reviews.map(id => <Field key={id} kind="group" label={`Findings of Code Review ${id}`}><Stack gap={2}>
            {findings.filter(finding => finding.reviewId === id).map(finding => choice(finding.id, finding.claim, whereFound(finding)))}
            <Link href={`#/runs/${encodeURIComponent(id)}/findings`}>Read their evidence and suggested fixes</Link>
          </Stack></Field>)}
          {comments.length > 0 && <Field kind="group" label="Comments on the draft"><Stack gap={2}>
            {comments.map(comment => choice(comment.id, comment.body, where(comment)))}
          </Stack></Field>}
        </>}
    </>}
  </Stack>
    {confirming && <ConfirmDialog open title="Send to rework?" confirmLabel="Send to rework" loading={busy}
      onCancel={() => { if (!busy) setConfirming(false); }} onConfirm={() => void apply()}>
      <Stack>
        <Text>{title} returns to work to address {chosen}, and the same draft is updated. The agent gets each finding in full. This spends tokens.</Text>
        {chosenFindings.map(finding => <Text key={finding.id} variant="small">{finding.claim}</Text>)}
        {chosenComments.map(comment => <Text key={comment.id} variant="small">{comment.body}</Text>)}
        <TextField type="multiline" rows={3} label="Note" hint="Optional. What the agent should know or do differently." value={note} onChange={setNote} disabled={busy} />
        {full && <ReworkRoundChoice value={round} onChange={setRound} disabled={busy} />}
        <CriteriaFields criteria={criteria} edits={edits} onChange={setEdits} disabled={busy} />
        {dialogError && <Banner tone="bad" focusOnChange detail={dialogError.detail}
          action={changes ? <Button size="sm" onClick={readAgain}>Read feedback again</Button> : undefined}>{dialogError.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
  </Panel>;
}
