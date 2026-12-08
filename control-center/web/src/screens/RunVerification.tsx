import { useState } from "react";
import type { components } from "../api/schema";
import { Button, DataTable, EmptyState, KeyValue, LogView, Panel, Pill, Stack } from "../design-system";
import { GateActions } from "./GateActions";
import { gateResultWord } from "./runWords";

type Detail = components["schemas"]["RunDetail"];
type Gate = NonNullable<Detail["gates"]>[number];
type GateRow = Gate & { id: string; key: string };

function rowKey(gate: Gate): string {
  return `${gate.unit || ""}/${gate.step}/${gate.attempt}/${gate.id}`;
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

/** The output shown first: a gate that waits for the operator, else the latest failed attempt with output. */
function firstSelection(gates: readonly Gate[]): string {
  const pending = gates.find(gate => gate.controlId);
  if (pending) return rowKey(pending);
  const failed = [...gates].reverse().find(gate => hasOutput(gate) && gate.outcome !== "pass");
  return failed ? rowKey(failed) : "";
}

/** Gate attempts grouped by unit, each attempt's output on request, and the pending gate's decision: the Verification tab. */
export function RunVerification({ run, detail, onChange }: { run: string; detail: Detail; onChange: () => void }) {
  const gates = detail.gates ?? [];
  const [selected, setSelected] = useState(() => firstSelection(gates));
  const groups = new Map<string, Gate[]>();
  for (const gate of gates) {
    const unit = gate.unit || "Run verification";
    groups.set(unit, [...(groups.get(unit) || []), gate]);
  }
  if (gates.length === 0) {
    return <EmptyState title="No checks yet">Gate attempts appear here once a unit's checks run, with their output and any decision they wait for.</EmptyState>;
  }
  const firstPending = gates.find(gate => gate.controlId);
  return <Panel title="Verification" actions={firstPending ? <GateActions run={run} gate={firstPending} onChange={onChange} /> : undefined}>
    <Stack gap={5}>{[...groups.entries()].map(([unit, unitGates]) => {
      const rows: GateRow[] = unitGates.map(gate => ({ ...gate, key: rowKey(gate), id: rowKey(gate) }));
      const shown = rows.find(row => row.key === selected);
      const pending = unitGates.filter(gate => gate.controlId && gate !== firstPending);
      return <Stack key={unit}>
        <KeyValue items={[{ label: "Unit", value: unit }]} />
        <DataTable label={`Gate attempts for ${unit}`} density="compact" rows={rows} columns={[
          { key: "step", label: "Gate" },
          { key: "attempt", label: "Attempt", numeric: true },
          { key: "outcome", label: "Result", render: gate => { const result = gateResultWord(gate); return <Pill tone={result.tone}>{result.word}</Pill>; } },
          { key: "infrastructureRetries", label: "Infrastructure retries", render: gate => gate.infrastructureRetries || 0, numeric: true, hideBelow: "narrow" },
          { key: "operator", label: "Operator", render: operatorNote, hideBelow: "narrow" },
          { key: "output", label: "Output", render: gate => !hasOutput(gate) ? "None recorded"
            : gate.key === selected ? "Shown below"
              : <Button size="sm" tone="ghost" onClick={() => setSelected(gate.key)}>Show output</Button> },
        ]} />
        {pending.map(gate => <GateActions key={rowKey(gate)} run={run} gate={gate} onChange={onChange} />)}
        {shown && hasOutput(shown) && <LogView label={`${unit} · ${shown.step}, attempt ${shown.attempt}`} wrap maxLines={12} lines={outputLines(shown)} />}
      </Stack>;
    })}</Stack>
  </Panel>;
}
