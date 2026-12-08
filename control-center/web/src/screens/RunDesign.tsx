import { useCallback, useEffect, useMemo, useState } from "react";
import { apiError, problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import {
  Banner, Button, Checkbox, ConfirmDialog, DesignDecision, Dialog, Disclosure, EmptyState, KeyValue, Loader, Markdown, Mono, Panel, Pill,
  PlanView, Row, Stack, Text, TextField, useToast, type DesignDecisionProps, type MarkdownCodeBlock, type StateTone,
} from "../design-system";
import { parseDesign } from "./designPlan";
import { readDesign } from "./designSections";
import { formatTokens } from "./runWords";

type Design = components["schemas"]["DesignActionResult"];

async function request(run: string, verb: string, method: string, body?: object, signal?: AbortSignal, digest?: string): Promise<Design> {
  const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/${verb}`, {
    method, signal,
    headers: { ...(body && { "Content-Type": "application/json" }), ...(digest && { "X-Design-SHA256": digest }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  const result = await response.json().catch(() => ({}));
  if (!response.ok) throw apiError(response.status, result, "Request failed.");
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

const writingPhases = ["planning", "replanning", "reviewing", "preparing"];

function verdictWord(verdict: string): { word: string; tone: StateTone } {
  const v = verdict.toLowerCase();
  if (["pass", "passed", "approved", "ok"].includes(v)) return { word: "Passed", tone: "ok" };
  if (["fail", "failed", "returned", "reject", "rejected", "changes_requested", "revise"].includes(v)) return { word: "Returned", tone: "bad" };
  return { word: verdict, tone: "idle" };
}

const short = (sha: string) => sha.slice(0, 8);

/** Has this exact revision passed independent review? The pack approves only such a revision. */
function reviewedRevision(design: Design): boolean {
  return Boolean(design.sha256) && design.design_reviewed_sha256 === design.sha256 && design.review_design_sha256 === design.sha256;
}

/** An empty last heading about the plan ("## Work plan"), which the architect writes above the plan block. */
const trailingPlanHeading = /(?:^|\n) {0,3}(#{1,6})[ \t]+([^\n]*\bplan\b[^\n]*?)[ \t#]*\s*$/i;

/** The decision summary's review, returned findings and revision parts, from the run's design record. */
function reviewParts(design: Design, revisionChanges: string | undefined): Pick<DesignDecisionProps, "review" | "returned" | "revision"> {
  const generation = design.plan_generation;
  const parts: Pick<DesignDecisionProps, "review" | "returned" | "revision"> = {};
  if (design.design_review_verdict) {
    const { word, tone } = verdictWord(design.design_review_verdict);
    const reviewed = design.design_reviewed_sha256;
    const current = !!reviewed && reviewed === design.sha256;
    parts.review = {
      verdict: word,
      tone: tone === "ok" && !current ? "wait" : tone,
      scope: current ? `Covers this revision · ${short(reviewed)}` : reviewed ? `Covers an earlier revision · ${short(reviewed)}` : undefined,
      ...(design.design_review_summary ? { summary: design.design_review_summary } : {}),
    };
  } else if (design.phase === "reviewing") {
    parts.review = { verdict: "In review", tone: "wait", scope: "An independent reviewer is checking this revision." };
  } else if (design.design_review_summary) {
    parts.review = { verdict: "Summary", tone: "idle", summary: design.design_review_summary };
  }
  if (design.design_review_reason) {
    parts.returned = {
      title: generation > 1 ? `What sent revision ${generation - 1} back` : "What was returned to the Architect",
      body: design.design_review_reason,
    };
  }
  if (generation > 1) {
    parts.revision = {
      title: `Revision ${generation}`,
      ...(revisionChanges ? { changes: revisionChanges } : {}),
      note: [
        revisionChanges ? undefined : "The design does not describe what changed in this revision.",
        "Earlier revisions are not stored, so a line-by-line comparison is not available.",
        design.design_review_reason ? "The findings that led to this revision are under Independent review." : undefined,
      ].filter(Boolean).join(" "),
    };
  }
  return parts;
}

/** The architect's design, its independent review, and the operator's approval: the Design & approval tab. */
export function RunDesign({ run, title = run, onChanged }: { run: string; title?: string; onChanged?(): void }) {
  const toast = useToast();
  const [design, setDesign] = useState<Design>();
  const [draft, setDraft] = useState<string>();
  const [note, setNote] = useState("");
  const [error, setError] = useState<Problem>();
  const [pending, setPending] = useState(false);
  const [confirm, setConfirm] = useState<"approve" | "send-back" | "save">();
  const [dialogError, setDialogError] = useState<Problem>();
  const [acknowledged, setAcknowledged] = useState(false);
  const [acknowledgeError, setAcknowledgeError] = useState("");
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    async function read() {
      try {
        const result = await request(run, "design", "GET", undefined, controller.signal);
        if (controller.signal.aborted) return;
        setDesign(result);
        setError(undefined);
        if (writingPhases.includes(result.phase)) timer = setTimeout(() => void read(), 5000);
      } catch (err) {
        if (!controller.signal.aborted) setError(problem(err, "Could not read the design."));
      }
    }
    void read();
    return () => { controller.abort(); clearTimeout(timer); };
  }, [run, revision]);

  const content = design?.content;
  const parsed = useMemo(() => content ? parseDesign(content) : undefined, [content]);
  const outline = useMemo(() => parsed ? readDesign(parsed.document) : undefined, [parsed]);
  const plan = parsed?.plan;
  // The plan block becomes the document's last section, so the contents list it; renderCode shows it as a PlanView.
  // A design that already ends in its own plan heading keeps that heading, once, instead of a second "Work plan".
  const documentSource = useMemo(() => {
    if (!parsed) return "";
    if (!plan || parsed.planSource === undefined) return parsed.document;
    const own = trailingPlanHeading.exec(parsed.document);
    const heading = own ? `${own[1]} ${own[2]}` : `${"#".repeat(outline?.sectionLevel ?? 2)} Work plan`;
    const prose = own ? parsed.document.slice(0, own.index).trimEnd() : parsed.document;
    return `${prose}\n\n${heading}\n\n\`\`\`bulletfarm-plan\n${parsed.planSource}\n\`\`\`\n`;
  }, [parsed, plan, outline]);
  // The section heading above names the plan, so the PlanView leaves out its own.
  const renderCode = useCallback((block: MarkdownCodeBlock) => block.lang === "bulletfarm-plan" && plan ? <Stack>
    <PlanView {...plan} heading="none" />
    <Disclosure summary="The plan as written (JSON)"><Mono variant="block" label="bulletfarm-plan">{block.text}</Mono></Disclosure>
  </Stack> : undefined, [plan]);

  async function change(verb: "design" | "approve" | "send-back") {
    setPending(true);
    if (verb === "design") setError(undefined); else setDialogError(undefined);
    const unchanged = verb === "design" && draft === design?.content;
    try {
      const body = verb === "design" ? { content: draft, sha256: design?.sha256 } : verb === "send-back" ? { note } : undefined;
      const result = await request(run, verb, verb === "design" ? "PUT" : "POST", body, undefined, verb === "approve" ? design?.sha256 : undefined);
      setDesign(result);
      setDraft(undefined);
      setNote("");
      setConfirm(undefined);
      const reviewing = verb === "design" && result.phase === "reviewing";
      toast.show("ok", verb === "approve" ? `Design for ${title} approved. Implementation starts.`
        : verb === "send-back" ? `Design for ${title} sent back to the Architect.`
          : reviewing ? (unchanged ? `An independent design review of ${title} has started.` : `Design for ${title} saved. An independent design review has started.`)
            : `Design for ${title} saved.`);
      setRevision(v => v + 1);
      onChanged?.();
    } catch (err) {
      const failure = problem(err, "Could not update the design.");
      // A failed save shows in the Decision panel, which offers to discard the edits and reload.
      if (verb === "design") { setConfirm(undefined); setError(failure); } else setDialogError(failure);
    } finally { setPending(false); }
  }

  if (design?.phase === "unavailable") {
    return <EmptyState title="No design yet">The Architect writes design.md in the spec folder once planning starts.</EmptyState>;
  }
  const waiting = design?.phase === "awaiting_approval";
  // Approval is offered only for the exact revision that passed review; an
  // unreviewed revision gets a review first.
  const approvable = Boolean(design && waiting && reviewedRevision(design));
  const unreviewed = Boolean(design?.content && waiting && !approvable);
  const reviewOnly = unreviewed && draft === design?.content;
  const writing = design && writingPhases.includes(design.phase);
  const state = design ? phaseWord(design.phase) : undefined;
  const questions = outline?.openQuestions?.items ?? [];
  const crew = plan ? `${plan.units.length === 1 ? "1 unit" : `${plan.units.length} units`}` : "";
  const review = design ? reviewParts(design, outline?.revision?.body) : {};
  // The decision summary is what a person reads first; the whole document waits behind
  // a disclosure unless there is no summary to read instead.
  const hasDecision = Boolean(outline?.summary || questions.length > 0 || review.review || review.returned || review.revision || plan);
  const lineCount = content ? content.trimEnd().split("\n").length : 0;

  function openApprove() {
    setDialogError(undefined);
    setAcknowledged(false);
    setAcknowledgeError("");
    setConfirm("approve");
  }

  function approve() {
    if (questions.length > 0 && !acknowledged) {
      setAcknowledgeError(questions.length === 1 ? "Confirm that you have read the open question." : "Confirm that you have read the open questions.");
      return;
    }
    void change("approve");
  }

  return <Stack gap={4}>
    <Panel title="Decision" actions={waiting && draft === undefined ? <>
      <Button size="sm" disabled={pending} onClick={() => { setDialogError(undefined); setConfirm("send-back"); }}>Send back…</Button>
      <Button size="sm" disabled={pending} onClick={() => setDraft(design?.content ?? "")}>Edit design</Button>
      {approvable && <Button size="sm" tone="primary" disabled={pending} onClick={openApprove}>Approve design</Button>}
    </> : undefined}>
      {error && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => { setDraft(undefined); setError(undefined); setRevision(v => v + 1); }}>{draft === undefined ? "Reload design" : "Discard edits and reload"}</Button>}>{error.message}</Banner>}
      {!design && !error && <Loader label="Reading the design" />}
      {unreviewed && draft === undefined && <Banner tone="wait" action={<Button size="sm" disabled={pending}
        onClick={() => { setDraft(design?.content ?? ""); setDialogError(undefined); setConfirm("save"); }}>Start review…</Button>}>
        This revision of the design has not passed independent review, so it cannot be approved yet. Start its review, edit it, or send it back.
      </Banner>}
      {design && state && <>
        <Row gap={2}>
          <Pill tone={state.tone}>{state.word}</Pill>
          {design.plan_generation > 0 && <Text as="span" variant="small">Revision {design.plan_generation}</Text>}
        </Row>
        {writing && !design.content && <Loader label={design.phase === "reviewing" ? "An independent reviewer is checking the design" : "The Architect is writing the design"} />}
        {design.content && <DesignDecision
          summary={outline?.summary}
          openQuestions={outline?.openQuestions?.body}
          openQuestionCount={questions.length}
          approved={state.word === "Approved"}
          {...review}
          plan={plan}
          planProblem={parsed?.planError ? <Banner tone="bad">{parsed.planError} The raw design remains available below.</Banner> : undefined}
        />}
      </>}
    </Panel>

    {design?.content && <Panel title="Design document">
      <KeyValue items={[{ label: "File", value: <Mono>{design.design_path}</Mono> }]} />
      {draft !== undefined ? <>
        <TextField label="Design Markdown" type="multiline" data rows={20} value={draft} onChange={setDraft} disabled={pending} />
        <Row>
          <Button disabled={pending} onClick={() => setDraft(undefined)}>Cancel edits</Button>
          <Button tone="primary" disabled={pending} onClick={() => { setDialogError(undefined); setConfirm("save"); }}>Save design…</Button>
        </Row>
      </> : <Disclosure summary={`Read the full design (${lineCount === 1 ? "1 line" : `${lineCount} lines`})`} defaultOpen={!hasDecision}>
        <Markdown source={documentSource} headingOffset={2} label="Technical design document" toc collapsible renderCode={renderCode} />
      </Disclosure>}
    </Panel>}

    {confirm === "approve" && <ConfirmDialog open title="Approve the design?" confirmLabel="Approve and start" loading={pending}
      onCancel={() => { if (!pending) setConfirm(undefined); }} onConfirm={approve}>
      <Stack>
        <Text>Approve the reviewed design for {title}?</Text>
        <Text variant="muted">
          Implementation starts now{crew ? ` on ${crew}` : ""} and spends tokens on the hands
          {plan?.budget ? `, within a budget of ${formatTokens(plan.budget)} tokens` : ""}.
        </Text>
        {questions.length > 0 && <>
          <Text>
            {questions.length === 1 ? "The design leaves one open question:" : `The design leaves ${questions.length} open questions:`}
          </Text>
          <Markdown source={questions.map((question, i) => `${i + 1}. ${question}`).join("\n")} headingOffset={3} />
          <Checkbox
            label={questions.length === 1
              ? "I have read the open question and resolved it, or accept the design with it open."
              : "I have read the open questions and resolved them, or accept the design with them open."}
            checked={acknowledged}
            onChange={checked => { setAcknowledged(checked); if (checked) setAcknowledgeError(""); }}
            error={acknowledgeError || undefined}
            disabled={pending}
          />
        </>}
        {dialogError && <Banner tone="bad" focusOnChange detail={dialogError.detail}>{dialogError.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
    {confirm === "save" && (reviewOnly ? <ConfirmDialog open title="Review this revision?" confirmLabel="Start review" loading={pending}
      onCancel={() => { if (!pending) { setConfirm(undefined); setDraft(undefined); } }} onConfirm={() => void change("design")}>
      <Stack>
        <Text>Start an independent design review of the current {design?.design_path ? <Mono>{design.design_path}</Mono> : "design.md"} for {title}?</Text>
        <Text variant="muted">The review spends tokens; the design comes back for approval when it passes.</Text>
      </Stack>
    </ConfirmDialog> : <ConfirmDialog open title="Save the design?" confirmLabel="Save and start review" loading={pending}
      onCancel={() => { if (!pending) setConfirm(undefined); }} onConfirm={() => void change("design")}>
      <Stack>
        <Text>Save your edits to {design?.design_path ? <Mono>{design.design_path}</Mono> : "design.md"} for {title}?</Text>
        <Text variant="muted">
          Saving makes this a new revision. An independent design review of it starts at once and spends tokens;
          the design comes back for approval when the review passes. A design the plan checks refuse is not saved.
        </Text>
      </Stack>
    </ConfirmDialog>)}
    {confirm === "send-back" && <Dialog open title="Send back" dismissible={!pending} onClose={() => setConfirm(undefined)} actions={<>
      <Button disabled={pending} onClick={() => setConfirm(undefined)}>Cancel</Button>
      <Button tone="primary" loading={pending} onClick={() => void change("send-back")}>Send back</Button>
    </>}>
      <Stack>
        <Text>Send the design for {title} back to the Architect? It writes a new revision, which is reviewed again before it returns to you. The revision and its review start at once and spend tokens.</Text>
        <TextField label="Revision note (optional)" type="multiline" rows={3} value={note} onChange={setNote} disabled={pending}
          hint="What to change. Left empty, the Architect revises the design as a whole." />
        {dialogError && <Banner tone="bad" focusOnChange detail={dialogError.detail}>{dialogError.message}</Banner>}
      </Stack>
    </Dialog>}
  </Stack>;
}
