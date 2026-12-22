import type { components } from "../api/schema";
import { DataTable, KeyValue, Panel, Stack, Text } from "../design-system";
import { formatDuration } from "./format";
import { humanize } from "./runWords";

type Timing = components["schemas"]["RunTiming"];

/** The parts elapsed time is divided into, in the order they are shown. */
const parts = [
  { key: "agentSeconds", label: "Agent work" }, { key: "gateSeconds", label: "Gates" },
  { key: "gcSeconds", label: "Waiting for Gas City" }, { key: "personSeconds", label: "Waiting for a person" },
  { key: "unknownSeconds", label: "Unknown" },
] as const;

/**
 * Where a finished run's time went, for the run and for each step. `reason` says why there is no timing:
 * the run has not finished, or it has not been worked out yet.
 */
export function RunTime({ run, timing, reason }: { run: string; timing?: Timing | null; reason: string }) {
  // Time nothing explains is shown only when there is some.
  const shown = parts.filter(part => part.key !== "unknownSeconds" || Boolean(timing?.unknownSeconds) || timing?.steps.some(step => step.unknownSeconds > 0));
  return <Panel title="Where the time went">
    {!timing ? <Text variant="muted">{reason || "The time of this run is not available."}</Text> : <Stack>
      <KeyValue items={[
        { label: "Elapsed", value: formatDuration(timing.elapsedSeconds), data: true },
        ...shown.map(part => ({ label: part.label, value: formatDuration(timing[part.key]), data: true })),
      ]} />
      {timing.unknownReasons.length > 0 && <Text variant="small">Unknown: {timing.unknownReasons.join(" ")}</Text>}
      <DataTable label={`Time by step of ${run}`} density="compact"
        rows={timing.steps.map((step, index) => ({ ...step, id: `${step.step}-${step.unit}-${step.round}-${index}` }))}
        empty="No step of this run is on record."
        columns={[
          { key: "step", label: "Step", render: step => `${humanize(step.step)}${step.round > 1 ? `, round ${step.round}` : ""}` },
          { key: "unit", label: "Unit", hideBelow: "narrow", render: step => step.unit || "—" },
          { key: "attempts", label: "Attempts", numeric: true, hideBelow: "narrow", render: step => step.attempts || "—" },
          { key: "outcome", label: "Outcome", hideBelow: "narrow", render: step => humanize(step.outcome) || "—" },
          { key: "elapsedSeconds", label: "Elapsed", numeric: true, render: step => formatDuration(step.elapsedSeconds) },
          ...shown.map(part => ({ key: part.key, label: part.label, numeric: true,
            render: (step: Timing["steps"][number]) => step[part.key] ? formatDuration(step[part.key]) : "—" })),
        ]} />
      <Text variant="small">Each line adds up to its elapsed time. Steps of parallel units overlap, so the steps together can take longer than the run.</Text>
    </Stack>}
  </Panel>;
}
