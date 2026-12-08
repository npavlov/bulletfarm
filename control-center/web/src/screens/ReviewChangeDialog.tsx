import { useState } from "react";
import type { components } from "../api/schema";
import { json, problem, requestJSON } from "../api/client";
import { Banner, Button, Checkbox, Dialog, Link, Row, Stack, Text, TextField, useToast } from "../design-system";

type Result = components["schemas"]["ReviewDispatchResult"];

/**
 * Reviews one change through a Code Review automation, or previews the
 * changes the automation would pick. Preview is free; "Start review" spends
 * tokens and is the stated consequence, so it needs no second confirmation.
 */
export function ReviewChangeDialog({ order, repository, onClose }: { order: string; repository: string; onClose: () => void }) {
  const toast = useToast();
  const [change, setChange] = useState("");
  const [force, setForce] = useState(false);
  const [result, setResult] = useState<Result>();
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const [busy, setBusy] = useState<"preview" | "start">();
  const target = change.trim();

  async function submit(dryRun: boolean) {
    setBusy(dryRun ? "preview" : "start");
    setError(undefined);
    setResult(undefined);
    try {
      const data = await requestJSON<Result>("/api/v1/reviews/dispatch",
        json("POST", { order, change: target || undefined, dryRun, force: Boolean(target) && force }), "Could not request the review.");
      setResult(data);
      if (!dryRun && data.status === "started") toast.show("ok", `Code Review started for ${repository} ${target}.`);
    } catch (e) {
      setError(problem(e, "Could not request the review."));
    } finally {
      setBusy(undefined);
    }
  }

  const summary = result && (result.reason || (result.status === "started"
    ? "Review started."
    : `${result.changes.length} eligible ${result.changes.length === 1 ? "change" : "changes"}.`));

  return <Dialog open size="lg" title="Review a change" onClose={onClose} dismissible={!busy}
    actions={<>
      <Button disabled={Boolean(busy)} onClick={onClose}>Close</Button>
      <Button loading={busy === "preview"} disabled={Boolean(busy)} onClick={() => void submit(true)}>Preview</Button>
      <Button tone="primary" loading={busy === "start"} disabled={Boolean(busy) || !target} onClick={() => void submit(false)}>Start review</Button>
    </>}>
    <Stack>
      <Text variant="muted">Preview lists the changes in {repository} this automation would review, without spending tokens. Start review reviews the change you name now and spends tokens.</Text>
      <TextField label="Change number or URL" hint="Leave blank and choose Preview to see what the automation would select."
        value={change} onChange={setChange} />
      <Checkbox label="Review again even if already reviewed" checked={force} disabled={!target} onChange={setForce} />
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      {result && <Stack gap={2}>
        <Text>{summary}</Text>
        {result.changes.map(item => <Row key={item.number} gap={2}>
          {item.url ? <Link href={item.url}>#{item.number} {item.title}</Link> : <Text as="span">#{item.number} {item.title}</Text>}
          {result.status === "started" && item.beadId && <Button size="sm" href={"#/runs/" + encodeURIComponent(item.beadId)}>Open run</Button>}
        </Row>)}
      </Stack>}
    </Stack>
  </Dialog>;
}
