import { useState } from "react";
import type { components } from "../api/schema";
import { json, problem, requestJSON } from "../api/client";
import { Banner, Button, Checkbox, ConfirmDialog, Dialog, Link, Row, Stack, Text, TextField, useToast } from "../design-system";
import { postsFindingsWords, reviewAgainWords, wholeChangeLabel } from "./automationWords";

type Result = components["schemas"]["ReviewDispatchResult"];
type Existing = components["schemas"]["ReviewExistingRun"];

/**
 * Reviews one change through a Code Review automation, or previews the
 * changes the automation would pick. Preview is free; "Start review" spends
 * tokens and is the stated consequence, so it needs no second confirmation.
 * A change already reviewed is skipped with that run named. Reviewing it
 * again (force) repeats work that exists, so it is confirmed first.
 */
export function ReviewChangeDialog({ order, repository, posts, onClose }: {
  order: string;
  repository: string;
  /** Whether the automation posts findings on the change, or only records them. */
  posts?: boolean;
  onClose: () => void;
}) {
  const toast = useToast();
  const [change, setChange] = useState("");
  const [force, setForce] = useState(false);
  const [full, setFull] = useState(false);
  // Set while the confirmation of a forced review is open: the run it repeats, when known.
  const [confirming, setConfirming] = useState<{ existing?: Existing }>();
  const [result, setResult] = useState<Result>();
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const [busy, setBusy] = useState<"preview" | "start">();
  const target = change.trim();
  const existing = result?.existing;

  async function submit(dryRun: boolean, again = force) {
    setBusy(dryRun ? "preview" : "start");
    setError(undefined);
    setResult(undefined);
    try {
      const data = await requestJSON<Result>("/api/v1/reviews/dispatch",
        json("POST", { order, change: target || undefined, dryRun, force: Boolean(target) && again, ...(target && again && full && { full: true }) }), "Could not request the review.");
      setResult(data);
      if (!dryRun && data.status === "started") toast.show("ok", `Code Review started for ${repository} ${target}.`);
    } catch (e) {
      setError(problem(e, "Could not request the review."));
    } finally {
      setBusy(undefined);
      setConfirming(undefined);
      setFull(false);
    }
  }

  const earlier = confirming?.existing;
  const confirmation = confirming && <ConfirmDialog open title={`Review ${target} again?`} confirmLabel="Start another review" loading={busy === "start"}
    onConfirm={() => { setForce(true); void submit(false, true); }} onCancel={() => { setConfirming(undefined); setFull(false); }}>
    <Stack>
      <Text>{earlier
        ? `Run ${earlier.runId} already reviewed ${earlier.sameHead ? "this revision" : "an earlier revision of this change"}. `
        : "A change that was already reviewed is reviewed again. "}
        {reviewAgainWords(earlier?.sameHead)} An active review is never duplicated.</Text>
      {!earlier?.sameHead && <Checkbox label={wholeChangeLabel} checked={full} onChange={setFull} />}
    </Stack>
  </ConfirmDialog>;

  const summary = result && (result.reason || (result.status === "started"
    ? "Review started."
    : `${result.changes.length} eligible ${result.changes.length === 1 ? "change" : "changes"}.`));

  return <><Dialog open size="lg" title="Review a change" onClose={onClose} dismissible={!busy}
    actions={<>
      <Button loading={busy === "preview"} disabled={Boolean(busy)} onClick={() => void submit(true)}>Preview</Button>
      <Button tone="primary" loading={busy === "start"} disabled={Boolean(busy) || !target}
        onClick={() => force ? setConfirming({}) : void submit(false)}>{force ? "Review again…" : "Start review"}</Button>
    </>}>
    <Stack>
      <Text variant="muted">Preview lists the changes in {repository} this automation would review, without spending tokens. Start review reviews the change you name now and spends tokens. {postsFindingsWords(posts)}</Text>
      <TextField label="Change number or URL" hint="Leave blank and choose Preview to see what the automation would select."
        value={change} onChange={setChange} />
      <Checkbox label="Review again even if already reviewed" checked={force} disabled={!target} onChange={setForce} />
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      {result && <Stack gap={2}>
        <Text>{[summary, result.changes.length > 0 && postsFindingsWords(result.postsFindings)].filter(Boolean).join(" ")}</Text>
        {existing && <Row gap={2}>
          <Button size="sm" href={"#/runs/" + encodeURIComponent(existing.runId)}>Open run {existing.runId}</Button>
          {!existing.active && <Button size="sm" onClick={() => setConfirming({ existing })}>Review again…</Button>}
        </Row>}
        {result.changes.map(item => {
          const run = item.runId || item.beadId;
          return <Row key={item.number} gap={2}>
            {item.url ? <Link href={item.url}>#{item.number} {item.title}</Link> : <Text as="span">#{item.number} {item.title}</Text>}
            {result.status === "started" && run && <Button size="sm" href={"#/runs/" + encodeURIComponent(run)}>Open run</Button>}
          </Row>;
        })}
      </Stack>}
    </Stack>
  </Dialog>{confirmation}</>;
}
