import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, KeyValue, Link, Panel, Stack } from "../design-system";

type Feedback = components["schemas"]["ReviewFeedback"];

export function ReviewFeedback({ run, onStarted }: { run: string; onStarted(): void }) {
  const [review, setReview] = useState<Feedback>();
  const [selected, setSelected] = useState<string[]>([]);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  const route = `/api/v1/runs/${encodeURIComponent(run)}/review-feedback`;

  async function read() {
    setBusy(true);
    setError("");
    setReview(undefined);
    setSelected([]);
    try {
      const response = await fetch(route);
      const body = await response.json();
      if (!response.ok) throw new Error(body.message || "Could not read review comments.");
      setReview(body);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function apply() {
    if (!review || !selected.length) return;
    setBusy(true);
    setError("");
    try {
      const response = await fetch(route, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ snapshot: review.snapshot, comments: selected }),
      });
      if (!response.ok) {
        const body = await response.json();
        throw new Error(body.message || "Could not schedule the selected comments.");
      }
      onStarted();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  return <Panel title="Review comments"><Stack>
    <Button onClick={read} disabled={busy}>{review ? "Refresh comments" : "Read review comments"}</Button>
    {error && <Banner tone="bad">{error}</Banner>}
    {review && <>
      <KeyValue items={[
        { label: "Change", value: <Link href={review.changeUrl}>{review.changeUrl}</Link> },
        { label: "Revision", value: review.headSha, data: true },
      ]} />
      {review.comments.length === 0 && <Banner tone="idle">No review comments on this change.</Banner>}
      {review.comments.map(comment => <Checkbox key={comment.id} label={comment.body}
        hint={[comment.author, [comment.path, comment.line].filter(Boolean).join(":"), comment.resolved && "Resolved", comment.outdated && "Outdated"].filter(Boolean).join(" · ")}
        checked={selected.includes(comment.id)} disabled={busy}
        onChange={checked => setSelected(current => checked ? [...current, comment.id] : current.filter(id => id !== comment.id))} />)}
      {review.comments.length > 0 && <Button disabled={busy || !selected.length} onClick={apply}>Address selected comments</Button>}
    </>}
  </Stack></Panel>;
}
