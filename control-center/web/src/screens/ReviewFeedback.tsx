import { useEffect, useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import {
  Banner, Button, Checkbox, ConfirmDialog, EmptyState, KeyValue, Link, Loader, Mono, Panel, Stack, Text, useToast,
} from "../design-system";
import { postJson, runPath, runRequest } from "./runApi";
import { shortSha } from "./runWords";

type Feedback = components["schemas"]["ReviewFeedback"];
type Comment = Feedback["comments"][number];

function where(comment: Comment): string {
  return [comment.author, [comment.path, comment.line].filter(Boolean).join(":"), comment.resolved && "Resolved", comment.outdated && "Outdated"]
    .filter(Boolean).join(" · ");
}

/** The published draft and its review comments, read when the tab opens: the Draft & feedback tab. */
export function ReviewFeedback({ run, title = run, onStarted }: { run: string; title?: string; onStarted(): void }) {
  const toast = useToast();
  const [review, setReview] = useState<Feedback>();
  const [selected, setSelected] = useState<string[]>([]);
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
      // Comments read again keep the choices that are still there.
      .then(body => {
        if (controller.signal.aborted) return;
        setReview(body);
        setSelected(current => current.filter(id => body.comments.some(comment => comment.id === id)));
        setReading(false);
      })
      .catch((e: Error) => { if (!controller.signal.aborted && e.name !== "AbortError") { setError(problem(e, "Could not read the review comments.")); setReading(false); } });
    return () => controller.abort();
  }, [route, revision]);

  // A comment added or edited since the read makes the selection stale: the server refuses it until the comments are read again.
  function readAgain() {
    setConfirming(false);
    setDialogError(undefined);
    setReading(true);
    setRevision(v => v + 1);
  }

  async function apply() {
    if (!review || !selected.length) return;
    setBusy(true);
    setDialogError(undefined);
    try {
      await runRequest(route, postJson({ snapshot: review.snapshot, comments: selected }));
      toast.show("ok", `${selected.length === 1 ? "One comment" : `${selected.length} comments`} sent to rework for ${title}.`);
      setConfirming(false);
      onStarted();
    } catch (e) {
      setDialogError(problem(e, "Could not send the selected feedback to rework."));
    } finally {
      setBusy(false);
    }
  }

  const chosen = review?.comments.filter(comment => selected.includes(comment.id)) ?? [];
  return <Panel title="Draft & feedback" actions={review && <>
    <Button size="sm" disabled={busy} loading={reading} onClick={readAgain}>Read comments again</Button>
    {review.comments.length > 0 && <Button size="sm" disabled={busy || reading || !selected.length}
      onClick={() => { setDialogError(undefined); setConfirming(true); }}>Address selected comments…</Button>}
  </>}><Stack>
    {error && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Retry</Button>}>{error.message}</Banner>}
    {!review && !error && <Loader label="Reading review comments" />}
    {review && <>
      <KeyValue items={[
        { label: "Draft", value: <Link href={review.changeUrl}>{review.changeUrl}</Link> },
        { label: "Revision", value: <Mono>{shortSha(review.headSha)}</Mono>, data: true },
      ]} />
      {review.comments.length === 0
        ? <EmptyState title="No comments" headingLevel={3}>Review comments on the draft appear here, ready to send to rework.</EmptyState>
        : <>
          <Text variant="muted">Choose the comments the run should address. Only the chosen ones go to rework.</Text>
          {review.comments.map(comment => <Checkbox key={comment.id} label={comment.body} hint={where(comment)}
            checked={selected.includes(comment.id)} disabled={busy || reading}
            onChange={checked => setSelected(current => checked ? [...current, comment.id] : current.filter(id => id !== comment.id))} />)}
        </>}
    </>}
  </Stack>
    {confirming && <ConfirmDialog open title="Address comments?" confirmLabel="Send to rework" loading={busy}
      onCancel={() => { if (!busy) setConfirming(false); }} onConfirm={() => void apply()}>
      <Stack>
        <Text>{title} returns to implementation to address {chosen.length === 1 ? "this comment" : `these ${chosen.length} comments`}. This spends tokens.</Text>
        {chosen.map(comment => <Text key={comment.id} variant="small">{comment.body}</Text>)}
        {dialogError && <Banner tone="bad" focusOnChange detail={dialogError.detail}
          action={<Button size="sm" onClick={readAgain}>Read comments again</Button>}>{dialogError.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
  </Panel>;
}
