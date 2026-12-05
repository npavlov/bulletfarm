import { useState } from "react";
import { Field, Panel, SegmentedControl } from "../design-system";
import { readDefaultRunMode, storeDefaultRunMode, type RunMode } from "./runPreferences";

export function RunSettings() {
  const [mode, setMode] = useState<RunMode>(() => readDefaultRunMode());
  function change(value: RunMode) {
    setMode(value);
    storeDefaultRunMode(value);
  }
  return <Panel title="New features"><Field label="Default design approval" kind="group"
    hint="Used for a new Full-flow dispatch on this device. Every run confirms its own mode before starting; Direct flow does not use design approval.">
    <SegmentedControl label="Default design approval" value={mode} onChange={change}
      options={[{ value: "manual", label: "Manual" }, { value: "automatic", label: "Automatic" }]} />
  </Field></Panel>;
}
