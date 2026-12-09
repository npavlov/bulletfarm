import { useState } from "react";
import type { components } from "../api/schema";
import { Button, DataTable, EmptyState, LogView, Panel, Pill, Stack, Timestamp } from "../design-system";
import { GateActions } from "./GateActions";
import { gateResultWord, gateStepWord } from "./runWords";

type Detail = components["schemas"]["RunDetail"];
type Gate = NonNullable<Detail["gates"]>[number];
type GateRow = Gate & { id: string; key: string; name: string };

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
  if (gates.length === 0) {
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
