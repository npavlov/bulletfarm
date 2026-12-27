import { useState } from "react";
import type { components } from "../api/schema";
import { Checkbox, Field, SegmentedControl, Stack, Text, TextField } from "../design-system";
import type { CriteriaEdits, ReworkRound } from "./reworkScopeData";

type Criterion = components["schemas"]["RunCriterion"];

const roundHints: Record<ReworkRound, string> = {
  light: "Solo makes the change on the run branch. Nobody changes or reviews the design; the checks and the publication gate run as always.",
  full: "The Architect revises the design, it is reviewed again, and the crew builds and tests its units.",
};

/** Who works on a full run's rework, and when one agent is the wrong choice. */
export function ReworkRoundChoice({ value, onChange, disabled }: { value: ReworkRound; onChange(value: ReworkRound): void; disabled?: boolean }) {
  return <Stack gap={2}>
    <Field kind="group" label="Who works" hint={roundHints[value]}>
      <SegmentedControl<ReworkRound> label="Who works" value={value} onChange={onChange} disabled={disabled}
        options={[{ value: "light", label: "One agent" }, { value: "full", label: "Full round" }]} />
    </Field>
    {value === "light" && <Text variant="small">
      Choose the full round when the change needs a new or different unit, changes an interface or data shape the design settles,
      needs a decision the design does not contain, or needs independent review or testing.
    </Text>}
  </Stack>;
}

/** Lets the operator say that the rework changes acceptance criteria, and how each one reads from now on. */
export function CriteriaFields({ criteria, edits, onChange, disabled }: {
  criteria: Criterion[];
  edits: CriteriaEdits;
  onChange(edits: CriteriaEdits): void;
  disabled?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const texts = [...new Set(criteria.map(item => item.criterion))];
  if (texts.length === 0) return null;
  function toggle(text: string, checked: boolean) {
    const rest = Object.fromEntries(Object.entries(edits).filter(([original]) => original !== text));
    onChange(checked ? { ...rest, [text]: text } : rest);
  }
  return <Stack gap={2}>
    <Checkbox label="This changes an acceptance criterion" disabled={disabled} checked={open}
      hint="The original stays readable. The agents, the Tester and the final gate use the new text."
      onChange={checked => { setOpen(checked); if (!checked) onChange({}); }} />
    {open && <Field kind="group" label="Criteria to change"><Stack gap={2}>
      {texts.map(text => <Stack key={text} gap={2}>
        <Checkbox label={text} checked={text in edits} disabled={disabled} onChange={checked => toggle(text, checked)} />
        {text in edits && <TextField type="multiline" rows={2} label={`New text of: ${text}`} value={edits[text] ?? ""} required disabled={disabled}
          onChange={value => onChange({ ...edits, [text]: value })} />}
      </Stack>)}
    </Stack></Field>}
  </Stack>;
}
