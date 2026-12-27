import { useState } from "react";
import type { components } from "../api/schema";
import { Button, DataTable, EmptyState, LogView, Mono, Panel, Pill, Stack, Text, Timestamp } from "../design-system";
import { GateActions } from "./GateActions";
import { gateResultWord, gateStepWord } from "./runWords";
import { criterionRoleWord, criterionStateWord, verifiedCheckWord } from "./vocabulary";

type Detail = components["schemas"]["RunDetail"];
type Gate = NonNullable<Detail["gates"]>[number];
type GateRow = Gate & { id: string; key: string; name: string };
type Verified = NonNullable<Detail["verification"]>;
type VerifiedRow = Verified["commands"][number] & { id: string };
type ChangedCriterion = NonNullable<Detail["criteriaChanges"]>[number];
type CriterionRow = NonNullable<Verified["criteria"]>[number] & { id: string };

function rowKey(gate: Gate): string {
  return `${gate.unit || ""}/${gate.step}/${gate.round ?? 1}/${gate.attempt}/${gate.id}`;
}

function hasOutput(gate: Gate): boolean {
  return Boolean(gate.stdout || gate.stderr || gate.outcome === "error");
}

function outputLines(gate: Gate): string[] {
  return [
    gate.stdout, gate.stderr,
    gate.outcome === "error" && !gate.stdout && !gate.stderr && "Verification could not run; no output was recorded.",
    gate.truncated && "[output truncated]",
  ].filter(Boolean).join("\n").trimEnd().split("\n");
}

function operatorNote(gate: Gate): string {
  if (!gate.operator) return "—";
  return `${gate.operatorAction === "skip" ? "Skipped" : "Retried"} by ${gate.operator}${gate.operatorReason ? ` · ${gate.operatorReason}` : ""}`;
}

/** "Design", or "Design, round 2" when the step ran again in a later workflow (a design revision, a rework). */
function gateName(gate: Gate, rounds: ReadonlySet<string>): string {
  const step = gateStepWord(gate.step);
  return rounds.has(`${gate.unit || ""}/${gate.step}`) ? `${step}, round ${gate.round ?? 1}` : step;
}

function verifiedDetail(row: VerifiedRow): string {
  const notes = [
    row.advisory && "Advisory",
    row.checkResult === "failed" && row.exitCode != null && `Exit ${row.exitCode}`,
    row.reason,
  ].filter(Boolean);
  return notes.length ? notes.join(" · ") : "—";
}

/** The commands and tests that verified a criterion, or why nothing did. */
function verifiedBy(row: CriterionRow) {
  if (!row.verifiedBy?.length) return row.reason || "—";
  return <Stack gap={1}>{row.verifiedBy.map(check => <Text as="span" key={`${check.role}/${check.command}/${check.tests?.join()}`}>
    <Mono>{check.command}</Mono>{check.tests?.length ? <> · <Mono>{check.tests.join(", ")}</Mono></> : null} · {criterionRoleWord(check.role)}
  </Text>)}</Stack>;
}

/** What the final gate verified on the run branch before publishing, and what it left to Manual QA. */
function FinalVerification({ verification, changes = [] }: { verification: Verified; changes?: ChangedCriterion[] }) {
  const rows: VerifiedRow[] = verification.commands.map(command => ({ ...command, id: command.name }));
  const criteria: CriterionRow[] | undefined = verification.criteria?.map((item, index) => ({ ...item, id: `criterion-${index}` }));
  // With criteria recorded, the ones left to Manual QA are in their own table.
  const left = [
    ...verification.commands.filter(c => c.final && c.checkResult !== "passed")
      .map(c => ({ id: c.name, criterion: c.verifies ? `${c.name} — ${c.verifies}` : c.name, reason: `Final check ${verifiedCheckWord(c.checkResult).word.toLowerCase()}` })),
    ...(criteria ? [] : verification.manualQa).map((item, index) => ({ id: `qa-${index}`, criterion: item.criterion, reason: item.reason })),
  ];
  return <Panel title="Final verification">
    <Stack>
      <Text variant="small">
        Commands the final gate ran on <Mono>{verification.head.slice(0, 12)}</Mono>
        {verification.recordedAt && <> · <Timestamp value={verification.recordedAt} /></>}
      </Text>
      <DataTable<VerifiedRow> label="Final verification commands" density="compact" rows={rows}
        empty="The gate recorded no commands." columns={[
          { key: "name", label: "Command", render: row => <Stack gap={1}><Text as="span">{row.name}</Text><Mono>{row.command}</Mono></Stack> },
          { key: "verifies", label: "Verifies", render: row => row.verifies || (row.final ? "—" : "Project check") },
          { key: "checkResult", label: "Result", render: row => { const word = verifiedCheckWord(row.checkResult); return <Pill tone={word.tone}>{word.word}</Pill>; } },
          { key: "reason", label: "Detail", hideBelow: "narrow", render: verifiedDetail },
        ]} />
      {criteria ? <DataTable<CriterionRow> label="Acceptance criteria" density="compact" rows={criteria} columns={[
        { key: "criterion", label: "Acceptance criterion", render: row => row.unit
          ? <Stack gap={1}><Text as="span">{row.criterion}</Text><Text as="span" variant="small">Unit {row.unit}</Text></Stack> : row.criterion },
        { key: "criterionState", label: "Result", render: row => { const word = criterionStateWord(row.criterionState); return <Pill tone={word.tone}>{word.word}</Pill>; } },
        { key: "verifiedBy", label: "Verified by, or why not", render: verifiedBy },
      ]} /> : <Text variant="small">What verified each acceptance criterion was not recorded for this run.</Text>}
      {changes.length > 0 && <DataTable label="Changed acceptance criteria" density="compact"
        rows={changes.map((change, index) => ({ ...change, id: `change-${index}` }))} columns={[
          { key: "original", label: "Original criterion" },
          { key: "changed", label: "Changed by you to" },
          { key: "round", label: "Rework", numeric: true },
        ]} />}
      {left.length > 0 && <DataTable label="Left to Manual QA" density="compact" rows={left} columns={[
        { key: "criterion", label: "Left to Manual QA" },
        { key: "reason", label: "Why" },
      ]} />}
    </Stack>
  </Panel>;
}

/**
 * Gate attempts in the order the server recorded them, one panel for the run's own checks and
 * one per unit, every attempt's output on request, and the pending gate's decision: the Verification tab.
 */
export function RunVerification({ run, detail, onChange }: { run: string; detail: Detail; onChange: () => void }) {
  const gates = detail.gates ?? [];
  // Only a gate waiting for a decision opens its output on its own.
  const [selected, setSelected] = useState(() => {
    const pending = gates.find(gate => gate.controlId);
    return pending && hasOutput(pending) ? rowKey(pending) : "";
  });
  const verification = detail.verification;
  if (gates.length === 0) {
    if (verification) return <FinalVerification verification={verification} changes={detail.criteriaChanges} />;
    return <EmptyState title="No checks yet">Gate attempts appear here once a unit's checks run, with their output and any decision they wait for.</EmptyState>;
  }
  const rounds = new Set(gates.filter(gate => (gate.round ?? 1) > 1).map(gate => `${gate.unit || ""}/${gate.step}`));
  const groups = new Map<string, Gate[]>();
  for (const gate of gates) {
    const unit = gate.unit || "";
    groups.set(unit, [...(groups.get(unit) || []), gate]);
  }
  const firstPending = gates.find(gate => gate.controlId);
  return <Stack>
    {verification && <FinalVerification verification={verification} changes={detail.criteriaChanges} />}
    {[...groups.entries()].map(([unit, unitGates], index) => {
      const title = unit ? `Unit ${unit}` : "Run checks";
      const rows: GateRow[] = unitGates.map(gate => ({ ...gate, key: rowKey(gate), id: rowKey(gate), name: gateName(gate, rounds) }));
      const shown = rows.find(row => row.key === selected);
      const pending = unitGates.filter(gate => gate.controlId && gate !== firstPending);
      return <Panel key={unit} title={title}
        actions={index === 0 && firstPending ? <GateActions run={run} gate={firstPending} onChange={onChange} /> : undefined}>
        <Stack>
          <DataTable label={`Gate attempts: ${title}`} density="compact" rows={rows} columns={[
            { key: "name", label: "Step" },
            { key: "attempt", label: "Attempt", numeric: true },
            { key: "outcome", label: "Result", render: gate => { const result = gateResultWord(gate); return <Pill tone={result.tone}>{result.word}</Pill>; } },
            { key: "recordedAt", label: "Recorded", hideBelow: "narrow", render: gate => gate.recordedAt ? <Timestamp value={gate.recordedAt} /> : "Not recorded" },
            { key: "infrastructureRetries", label: "Infrastructure retries", render: gate => gate.infrastructureRetries || 0, numeric: true, hideBelow: "narrow" },
            { key: "operator", label: "Operator", render: operatorNote, hideBelow: "narrow" },
            { key: "output", label: "Output", render: gate => !hasOutput(gate) ? "—"
              : <Button size="sm" tone="ghost" aria-expanded={gate.key === selected}
                onClick={() => setSelected(gate.key === selected ? "" : gate.key)}>
                {gate.key === selected ? "Hide output" : "Show output"}
              </Button> },
          ]} />
          {pending.map(gate => <GateActions key={rowKey(gate)} run={run} gate={gate} onChange={onChange} />)}
          {shown && hasOutput(shown) && <LogView label={`${title} · ${shown.name}, attempt ${shown.attempt}`} wrap follow={false} maxLines={12} lines={outputLines(shown)} />}
        </Stack>
      </Panel>;
    })}
  </Stack>;
}
