import type { components } from "../api/schema";
import { DataTable, KeyValue, Link, Mono, Panel, Pill, Stack, Stepper, Timestamp, type KeyValueItem } from "../design-system";
import { flowWord, formatTokens, humanize, kindWords, modeWord, shortSha, unitStatusWord, verdictWord, type RunKind } from "./runWords";

type Detail = components["schemas"]["RunDetail"];
type Unit = Detail["units"][number];

const specialistWords: Record<string, string> = {
  backend: "Backend", frontend: "Frontend", fullstack: "Fullstack", security: "Security", solo: "Solo",
};

function facts(detail: Detail, tokensHref?: string): KeyValueItem[] {
  const run = detail.run;
  const kind = (run.kind ?? "legacy") as RunKind;
  const items: KeyValueItem[] = [{ label: "Type", value: kindWords[kind] }];
  if (kind === "feature") {
    if (detail.flow) items.push({ label: "Flow", value: detail.flow === "direct" ? "Direct (Solo implements the spec)" : `${flowWord(detail.flow)} (Architect, then hands)` });
    if (detail.mode) items.push({ label: "Design approval", value: modeWord(detail.mode) });
    if (run.source) items.push({ label: "Spec", value: run.sourceUrl ? <Link href={run.sourceUrl}>{run.source}</Link> : <Mono>{run.source}</Mono> });
    if (run.target || detail.baseCommit) {
      items.push({ label: "Target", value: <>{run.target || "Branch not recorded"}{detail.baseCommit ? <> @ <Mono>{shortSha(detail.baseCommit)}</Mono></> : null}</> });
    }
    items.push({ label: "Draft", value: detail.proposalUrl && /^https?:\/\//i.test(detail.proposalUrl)
      ? <Link href={detail.proposalUrl}>Open pull or merge request</Link> : "Not yet published" });
  }
  if (kind === "qa" && detail.qa) {
    items.push(
      { label: "Source feature", value: <Link href={"#/runs/" + encodeURIComponent(detail.qa.sourceRunId)}>{detail.qa.sourceRunId}</Link> },
      { label: "Tested revision", value: <Mono>{shortSha(detail.qa.headSha)}</Mono>, data: true },
    );
    if (detail.qa.automationName) items.push({ label: "Automation", value: detail.qa.automationName });
    if (detail.qa.changeUrl) items.push({ label: "Source change", value: <Link href={detail.qa.changeUrl}>Open pull or merge request</Link> });
  }
  if (kind === "review" && detail.review) {
    const review = detail.review;
    items.push(
      { label: "Target", value: review.changeUrl ? <Link href={review.changeUrl}>{run.source || review.repository}</Link> : run.source || review.repository },
      { label: "Reviewed revision", value: <Mono>{shortSha(review.headSha)}</Mono>, data: true },
      { label: "Automation", value: review.orderName },
    );
    if (review.verdict) items.push({ label: "Verdict", value: verdictWord(review.verdict) });
    if (review.posted != null) items.push({ label: "Publication", value: review.posted ? "Posted to the forge" : "Report only" });
  }
  if (run.createdAt) items.push({ label: "Started", value: <Timestamp value={run.createdAt} /> });
  items.push({
    label: "Recorded tokens",
    value: detail.tokens != null
      ? <>{formatTokens(detail.tokens)}{tokensHref ? <> · <Link href={tokensHref}>by role and model</Link></> : null}</>
      : "Not measured",
    data: true,
  });
  return items;
}

/** The run's units and facts: the Progress tab. Reads nothing itself; the run view polls the detail. */
export function RunProgress({ detail, tokensHref }: { detail: Detail; tokensHref?: string }) {
  const hasSpecialists = detail.units.some(unit => unit.implementationRole);
  return <Stack>
    {!!detail.stages?.length && <Panel title="Stages"><Stepper label="Run stages" steps={detail.stages} /></Panel>}
    <Panel title="Units">
      <DataTable label="Run units" rows={detail.units} columns={[
        { key: "title", label: "Unit" },
        ...(hasSpecialists ? [
          { key: "implementationRole", label: "Specialist", render: (unit: Unit) => unit.implementationRole ? specialistWords[unit.implementationRole] ?? humanize(unit.implementationRole) : "—" },
          { key: "tester", label: "Tester", render: (unit: Unit) => unit.tester == null ? "—" : (unit.tester ? "Assigned" : "Omitted") },
        ] : []),
        { key: "status", label: "State", render: (unit: Unit) => { const state = unitStatusWord(unit.status); return <Pill tone={state.tone}>{state.word}</Pill>; } },
      ]} empty="No units yet. They appear once the work is planned." />
    </Panel>
    <Panel title="Details">
      <KeyValue items={facts(detail, tokensHref)} />
    </Panel>
  </Stack>;
}
