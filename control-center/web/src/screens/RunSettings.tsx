import { useState } from "react";
import { Field, Panel, SegmentedControl, Stack, Text, useToast } from "../design-system";
import { readDefaultRunMode, storeDefaultRunMode, type RunMode } from "./runPreferences";

/** Settings › Preferences: defaults kept on this device. The theme has one toggle, with the section navigation. */
export function RunSettings() {
  const toast = useToast();
  const [mode, setMode] = useState<RunMode>(() => readDefaultRunMode());
  function change(value: RunMode) {
    setMode(value);
    storeDefaultRunMode(value);
    toast.show("ok", `New full-flow features on this device default to ${value} design approval.`);
  }
  return <Panel title="New features"><Stack>
    <Field label="Default design approval" kind="group"
      hint="Used for a new Full-flow dispatch on this device. Every run confirms its own mode before starting; Direct flow does not use design approval.">
      <SegmentedControl label="Default design approval" value={mode} onChange={change}
        options={[{ value: "manual", label: "Manual" }, { value: "automatic", label: "Automatic" }]} />
    </Field>
    <Text variant="small">Theme: switch between Night and Day with the Night / Day toggle under the section list, or at the top on a phone.</Text>
  </Stack></Panel>;
}
