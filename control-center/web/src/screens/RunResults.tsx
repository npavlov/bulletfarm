import { useState } from "react";
import type { components } from "../api/schema";
import { Button, DataTable, EmptyState, KeyValue, LogView, Panel, Pill, Stack, Text, type StateTone } from "../design-system";
import { QAReportDetail } from "./ManualQA";
import { humanize, phaseWord, runPhase, verdictWord } from "./runWords";

type Detail = components["schemas"]["RunDetail"];
type Finding = NonNullable<Detail["review"]>["findings"][number];

/** A QA run's plan, criteria and evidence, failed rows first: the Results tab. */
export function QAResults({ detail }: { detail: Detail }) {
  const report = detail.qa;
  if (!report) return <EmptyState title="No QA report yet">The plan, each criterion's result and its evidence appear here as the QA agent records them.</EmptyState>;
  return <Panel title="Results"><QAReportDetail report={report} /></Panel>;
}

const severityTone: Record<string, StateTone> = { critical: "bad", high: "bad", medium: "wait", low: "idle", info: "idle" };

const followUp: Record<string, { word: string; tone: StateTone }> = {
  new: { word: "New", tone: "wait" },
  open: { word: "Still open", tone: "bad" },
  resolved: { word: "Resolved by a person", tone: "idle" },
  fixed: { word: "Fixed", tone: "ok" },
};

function findingId(finding: Pick<Finding, "path" | "line">, index: number): string {
  return `${finding.path ?? ""}:${finding.line ?? ""}:${index}`;
}

/** Code Review's verified findings; choosing one shows its evidence and fix: the Findings tab. */
export function ReviewFindings({ detail }: { detail: Detail }) {
  const review = detail.review;
  // What became of the earlier review's findings: the fixed ones come last.
  const findings: (Omit<Finding, "followUp"> & { followUp?: string })[] = [...(review?.findings ?? []),
    ...(review?.fixedFindings ?? []).map(finding => ({ ...finding, followUp: "fixed" }))];
  const [selected, setSelected] = useState(() => findings.slice(0, 1).map(findingId).join(""));
  if (!review) return <EmptyState title="No review yet">Verified findings appear here once the reviewers and the final verification finish.</EmptyState>;
  const phase = phaseWord(runPhase(detail.run, detail));
  const rows = findings.map((finding, index) => ({ ...finding, id: findingId(finding, index), location: `${finding.path || "Summary"}:${finding.line || "—"}` }));
  const shown = rows.find(row => row.id === selected);
  // A run takes the findings of its published revision only.
  const feature = review.featureRunId;
  const current = Boolean(feature) && review.featurePublishedHead === review.headSha;
  return <Panel title="Findings" actions={feature && current && review.findings.length > 0
    ? <Button size="sm" href={`#/runs/${encodeURIComponent(feature)}/feedback`}>Choose findings for rework…</Button> : undefined}><Stack>
    {feature && !current && review.findings.length > 0 && <Text variant="muted">
      Run {feature} has published another revision since this review, so these findings cannot go to its rework. Review the change again.
    </Text>}
    <KeyValue items={[
      ...(review.failureReason ? [{ label: "Failure", value: review.failureReason }] : []),
      ...(review.verdict ? [{ label: "Verdict", value: verdictWord(review.verdict) }] : []),
      ...(review.posted != null ? [{ label: "Publication", value: review.posted ? "Posted to the forge" : "Report only" }] : []),
      ...(review.coverage === "changes" ? [{ label: "Covers", value: `The changes since ${review.previousHeadSha?.slice(0, 12)}, reviewed by run ${review.previousRunId}` }]
        : review.coverageReason ? [{ label: "Covers", value: `The whole change: ${review.coverageReason}` }] : []),
      ...(review.lanes.length ? [{ label: "Review lanes", value: review.lanes.map(humanize).join(", ") }] : []),
    ]} />
    {rows.length === 0
      ? <Text variant="muted">{!review.verdict && !phase.finished
        ? "The reviewers are still working. Verified findings appear here once the final reviewer has checked them."
        : phase.tone === "bad" ? "The review ended without a result. It says nothing about this revision."
        : "No verified findings on this revision."}</Text>
      : <DataTable label="Verified findings" rows={rows} columns={[
        { key: "location", label: "Location" },
        { key: "severity", label: "Severity", render: f => <Pill tone={severityTone[f.severity.toLowerCase()] ?? "idle"}>{humanize(f.severity)}</Pill> },
        ...(rows.some(row => row.followUp) ? [{ key: "followUp", label: "State", render: (f: typeof rows[number]) => {
          const state = followUp[f.followUp ?? ""];
          return state ? <Pill tone={state.tone}>{state.word}</Pill> : "—";
        } }] : []),
        { key: "confidence", label: "Confidence", render: f => humanize(f.confidence) },
        { key: "claim", label: "Finding" },
        { key: "details", label: "Evidence", render: f => f.id === selected ? "Shown below"
          : <Button size="sm" tone="ghost" onClick={() => setSelected(f.id)}>Show evidence</Button> },
      ]} />}
    {shown && <LogView label={shown.claim} wrap maxLines={12} lines={[...(shown.impact ? ["Impact: " + shown.impact] : []), "Evidence: " + shown.evidence, "Suggested fix: " + shown.suggestedFix]} />}
  </Stack></Panel>;
}
