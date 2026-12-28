import type { components } from "../api/schema";
import { DataTable, KeyValue, Link, Mono, Panel, Pill, Stack, Stepper, Timestamp, type KeyValueItem } from "../design-system";
import { flowWord, formatTokens, humanize, kindWords, modeWord, runTitle, shortSha, unitStatusWord, verdictWord, type RunKind } from "./runWords";
import { branchWords, type UpdateStatus } from "./updateStatus";

type Detail = components["schemas"]["RunDetail"];
type Unit = Detail["units"][number];

const specialistWords: Record<string, string> = {
  backend: "Backend", frontend: "Frontend", fullstack: "Fullstack", security: "Security", solo: "Solo",
};

function facts(detail: Detail, tokensHref?: string, branch?: UpdateStatus): KeyValueItem[] {
  const run = detail.run;
  const kind = (run.kind ?? "legacy") as RunKind;
  const items: KeyValueItem[] = [{ label: "Type", value: kindWords[kind] }];
  if (kind === "feature") {
    if (detail.flow) items.push({ label: "Flow", value: detail.flow === "direct" ? "Direct (Solo implements the spec)" : `${flowWord(detail.flow)} (Architect, then hands)` });
    if (run.lightRework) items.push({ label: "This round", value: "Light rework (Solo on the run branch)" });
    // Direct flow has no design, so no design approval.
    if (detail.mode && detail.flow !== "direct") items.push({ label: "Design approval", value: modeWord(detail.mode) });
    if (run.source) items.push({ label: "Spec", value: run.sourceUrl ? <Link href={run.sourceUrl}>{run.source}</Link> : <Mono>{run.source}</Mono> });
    if (run.target || detail.baseCommit) {
      items.push({ label: "Target", value: <>{run.target || "Branch not recorded"}{detail.baseCommit ? <> @ <Mono>{shortSha(detail.baseCommit)}</Mono></> : null}</> });
    }
    if (branch) items.push({ label: "Branch", value: branchWords(branch) });
    items.push({ label: "Draft", value: detail.proposalUrl && /^https?:\/\//i.test(detail.proposalUrl)
      ? <Link href={detail.proposalUrl}>Open pull or merge request</Link> : "Not yet published" });
  }
  if (kind === "qa" && detail.qa) {
    const feature = sourceFeatureTitle(run);
    items.push({ label: "Source feature", value: <Link href={"#/runs/" + encodeURIComponent(detail.qa.sourceRunId)}>
      {feature ? <>{feature} (<Mono>{detail.qa.sourceRunId}</Mono>)</> : <Mono>{detail.qa.sourceRunId}</Mono>}
    </Link> });
    if (detail.qa.headSha) items.push({ label: "Tested revision", value: <Mono>{shortSha(detail.qa.headSha)}</Mono>, data: true });
    if (detail.qa.automationName) items.push({ label: "Automation", value: detail.qa.automationName });
    if (detail.qa.changeUrl) items.push({ label: "Source change", value: <Link href={detail.qa.changeUrl}>Open pull or merge request</Link> });
  }
  if (kind === "review" && detail.review) {
    const review = detail.review;
    items.push({ label: "Target", value: review.changeUrl ? <Link href={review.changeUrl}>{run.source || review.repository}</Link> : run.source || review.repository });
    if (review.headSha) items.push({ label: "Reviewed revision", value: <Mono>{shortSha(review.headSha)}</Mono>, data: true });
    if (review.orderName) items.push({ label: "Automation", value: review.orderName });
    if (review.verdict) items.push({ label: "Verdict", value: verdictWord(review.verdict) });
    if (review.posted != null) items.push({ label: "Publication", value: review.posted ? "Posted to the forge" : "Report only" });
  }
  if (run.createdAt) items.push({ label: "Started", value: <Timestamp value={run.createdAt} /> });
  const cacheRead = detail.cacheReadTokens;
  items.push({
    label: detail.tokens != null && cacheRead != null ? "New tokens" : "Recorded tokens",
    value: detail.tokens != null
      ? <>{formatTokens(detail.tokens - (cacheRead ?? 0))}{tokensHref ? <> · <Link href={tokensHref}>by role, model and step</Link></> : null}</>
      : "Not measured",
    data: true,
  });
  if (detail.tokens != null && cacheRead != null) items.push({ label: "Cache reads", value: formatTokens(cacheRead), data: true });
  return items;
}

/** pack: a QA run is titled "Manual QA: <source feature title>" when it is created. */
function sourceFeatureTitle(run: Detail["run"]): string {
  // The feature's own title, without the QA run's "Manual QA:" prefix or "QA of" wording.
  return /^(ai\s+)?manual qa\s*:/i.test(run.title ?? "") ? runTitle({ id: "", title: run.title }) : "";
}

/** What the units panel is called for each run type. QA and Code Review runs plan no units: they list their agents' steps, if any. */
const unitPanels: Record<RunKind, { title: string; label: string } | undefined> = {
  feature: { title: "Units", label: "Run units" },
  legacy: { title: "Units", label: "Run units" },
  qa: { title: "QA steps", label: "AI Manual QA steps" },
  review: { title: "Review steps", label: "Code Review steps" },
};

/** The run's units and facts: the Progress tab. Reads nothing itself; the run view polls the detail. */
export function RunProgress({ detail, branch, tokensHref }: {
  detail: Detail;
  /** A finished feature's branch against its target, once read. */
  branch?: UpdateStatus;
  tokensHref?: string;
}) {
  const kind = (detail.run.kind ?? "legacy") as RunKind;
  const hasSpecialists = detail.units.some(unit => unit.implementationRole);
  const tracked = kind === "qa" || kind === "review";
  const units = tracked && detail.units.length === 0 ? undefined : unitPanels[kind];
  return <Stack>
    {!!detail.stages?.length && <Panel title="Stages"><Stepper label="Run stages" steps={detail.stages} /></Panel>}
    {units && <Panel title={units.title}>
      <DataTable label={units.label} rows={detail.units} columns={[
        { key: "title", label: "Unit" },
        ...(hasSpecialists ? [
          { key: "implementationRole", label: "Specialist", render: (unit: Unit) => unit.implementationRole ? specialistWords[unit.implementationRole] ?? humanize(unit.implementationRole) : "—" },
          { key: "tester", label: "Tester", render: (unit: Unit) => unit.tester == null ? "—" : (unit.tester ? "Assigned" : "Omitted") },
        ] : []),
        { key: "status", label: "State", render: (unit: Unit) => { const state = unitStatusWord(unit.status); return <Pill tone={state.tone}>{state.word}</Pill>; } },
      ]} empty="No units yet. They appear once the work is planned." />
    </Panel>}
    <Panel title="Details">
      <KeyValue items={facts(detail, tokensHref, branch)} />
    </Panel>
  </Stack>;
}
