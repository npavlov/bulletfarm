import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import {
  Banner, Button, ConfirmDialog, Dialog, EmptyState, KeyValue, Loader, Markdown, Panel, Pill, PlanView, Row, Stack, Text, TextField,
  useToast, type StateTone,
} from "../design-system";
import { parseDesign } from "./designPlan";
import { formatTokens } from "./runWords";

type Design = components["schemas"]["DesignActionResult"];

async function request(run: string, verb: string, method: string, body?: object, signal?: AbortSignal, digest?: string): Promise<Design> {
  const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/${verb}`, {
    method, signal,
    headers: { ...(body && { "Content-Type": "application/json" }), ...(digest && { "X-Design-SHA256": digest }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  const result = await response.json();
  if (!response.ok) throw new Error(result.message || `Request failed (HTTP ${response.status}).`);
  return result;
}

const designPhases: Record<string, { word: string; tone: StateTone }> = {
  preparing: { word: "Not started", tone: "idle" },
  awaiting_answers: { word: "Waiting for answers", tone: "wait" },
  planning: { word: "Architect writing", tone: "wait" },
  replanning: { word: "Architect revising", tone: "wait" },
  reviewing: { word: "In design review", tone: "wait" },
  awaiting_approval: { word: "Awaiting approval", tone: "wait" },
  blocked: { word: "Run blocked", tone: "bad" },
  aborted: { word: "Run aborted", tone: "bad" },
  failed: { word: "Run failed", tone: "bad" },
};

function phaseWord(phase: string): { word: string; tone: StateTone } {
  // Every later phase (approved, implementing, testing, draft, closed) means the design was approved.
  return designPhases[phase] ?? (phase ? { word: "Approved", tone: "ok" } : { word: "Not recorded", tone: "idle" });
}

/** The architect's design, its independent review, and the operator's approval: the Design & approval tab. */
export function RunDesign({ run, title = run, onChanged }: { run: string; title?: string; onChanged?(): void }) {
  const toast = useToast();
  const [design, setDesign] = useState<Design>();
  const [draft, setDraft] = useState<string>();
  const [note, setNote] = useState("");
  const [error, setError] = useState("");
  const [pending, setPending] = useState(false);
  const [confirm, setConfirm] = useState<"approve" | "send-back">();
  const [dialogError, setDialogError] = useState("");
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    async function read() {
      try {
        const result = await request(run, "design", "GET", undefined, controller.signal);
        if (controller.signal.aborted) return;
        setDesign(result);
        setError("");
        if (["planning", "replanning", "reviewing", "preparing"].includes(result.phase)) timer = setTimeout(() => void read(), 5000);
      } catch (err) {
        if (!controller.signal.aborted) setError(err instanceof Error ? err.message : "Could not read the design.");
      }
    }
    void read();
    return () => { controller.abort(); clearTimeout(timer); };
  }, [run, revision]);

  async function change(verb: "design" | "approve" | "send-back") {
    setPending(true);
    if (verb === "design") setError(""); else setDialogError("");
    try {
      const body = verb === "design" ? { content: draft, sha256: design?.sha256 } : verb === "send-back" ? { note } : undefined;
      const result = await request(run, verb, verb === "design" ? "PUT" : "POST", body, undefined, verb === "approve" ? design?.sha256 : undefined);
      setDesign(result);
      setDraft(undefined);
      setNote("");
      setConfirm(undefined);
      toast.show("ok", verb === "approve" ? `Design for ${title} approved. Implementation starts.`
        : verb === "send-back" ? `Design for ${title} sent back to the Architect.` : `Design for ${title} saved.`);
      if (verb !== "design") {
        setRevision(v => v + 1);
        onChanged?.();
      }
    } catch (err) {
      const message = err instanceof Error ? err.message : "Could not update the design.";
      if (verb === "design") setError(message); else setDialogError(message);
    } finally { setPending(false); }
  }

  if (design?.phase === "unavailable") {
    return <EmptyState title="No design yet">The Architect writes design.md in the spec folder once planning starts.</EmptyState>;
  }
  const waiting = design?.phase === "awaiting_approval";
  const parsed = design?.content ? parseDesign(design.content) : undefined;
  const plan = parsed?.plan;
  const writing = design && ["planning", "replanning", "reviewing", "preparing"].includes(design.phase);
  const state = design ? phaseWord(design.phase) : undefined;
  const crew = plan ? `${plan.units.length === 1 ? "1 unit" : `${plan.units.length} units`}` : "";
  return <Panel title="Design" actions={waiting && draft === undefined ? <>
    <Button size="sm" disabled={pending} onClick={() => { setDialogError(""); setConfirm("send-back"); }}>Send back…</Button>
    <Button size="sm" disabled={pending} onClick={() => setDraft(design?.content ?? "")}>Edit design</Button>
    <Button size="sm" tone="primary" disabled={pending || !design?.sha256} onClick={() => { setDialogError(""); setConfirm("approve"); }}>Approve design</Button>
  </> : undefined}><Stack>
    {error && <Banner tone="bad" action={<Button size="sm" onClick={() => { setDraft(undefined); setError(""); setRevision(v => v + 1); }}>{draft === undefined ? "Reload design" : "Discard edits and reload"}</Button>}>{error}</Banner>}
    {!design && !error && <Loader label="Reading the design" />}
    {design && state && <>
      <Row><Pill tone={state.tone}>{state.word}</Pill></Row>
      {writing && !design.content && <Loader label={design.phase === "reviewing" ? "An independent reviewer is checking the design" : "The Architect is writing the design"} />}
      {(design.design_review_verdict || design.design_review_summary || design.design_review_reason) && <KeyValue items={[
        ...(design.design_review_verdict ? [{ label: "Independent review", value: design.design_reviewed_sha256 === design.sha256 ? `${design.design_review_verdict} · this revision` : design.design_review_verdict }] : []),
        ...(design.design_review_summary ? [{ label: "Plan checker", value: design.design_review_summary }] : []),
        ...(design.design_review_reason ? [{ label: "Returned findings", value: design.design_review_reason }] : []),
        ...(design.plan_generation > 1 ? [{ label: "Generation", value: String(design.plan_generation), data: true }] : []),
      ]} />}
      {parsed?.planError && <Banner tone="bad">{parsed.planError} The raw design remains available below.</Banner>}
      {draft !== undefined ? <>
        <TextField label="Design Markdown" type="multiline" data rows={14} value={draft} onChange={setDraft} disabled={pending} />
        <Row>
          <Button disabled={pending} onClick={() => setDraft(undefined)}>Cancel edits</Button>
          <Button tone="primary" loading={pending} onClick={() => void change("design")}>Save design</Button>
        </Row>
      </> : design.content && <>
        <Markdown source={parsed?.document ?? design.content} label="Technical design document" />
        {plan && <PlanView {...plan} />}
      </>}
    </>}
  </Stack>
    {confirm === "approve" && <ConfirmDialog open title="Approve the design?" confirmLabel="Approve and start" loading={pending}
      onCancel={() => { if (!pending) setConfirm(undefined); }} onConfirm={() => void change("approve")}>
      <Stack>
        <Text>Approve the reviewed design for {title}?</Text>
        <Text variant="muted">
          Implementation starts now{crew ? ` on ${crew}` : ""} and spends tokens on the hands
          {plan?.budget ? `, within a budget of ${formatTokens(plan.budget)} tokens` : ""}.
        </Text>
        {dialogError && <Banner tone="bad" focusOnChange>{dialogError}</Banner>}
      </Stack>
    </ConfirmDialog>}
    {confirm === "send-back" && <Dialog open title="Send back" dismissible={!pending} onClose={() => setConfirm(undefined)} actions={<>
      <Button disabled={pending} onClick={() => setConfirm(undefined)}>Cancel</Button>
      <Button tone="primary" loading={pending} onClick={() => void change("send-back")}>Send back</Button>
    </>}>
      <Stack>
        <Text>Send the design for {title} back to the Architect? It writes a new revision, which is reviewed again before it returns to you.</Text>
        <TextField label="Revision note (optional)" type="multiline" rows={3} value={note} onChange={setNote} disabled={pending}
          hint="What to change. Left empty, the Architect revises the design as a whole." />
        {dialogError && <Banner tone="bad" focusOnChange>{dialogError}</Banner>}
      </Stack>
    </Dialog>}
  </Panel>;
}
