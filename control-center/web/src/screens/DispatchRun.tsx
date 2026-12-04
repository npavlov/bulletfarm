import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, Field, Panel, Row, SegmentedControl, Stack, TextField } from "../design-system";

export function DispatchRun({ onStarted }: { onStarted: (id: string) => void }) {
  const [spec, setSpec] = useState("");
  const [flow, setFlow] = useState<"full" | "direct">("full");
  const [tester, setTester] = useState(true);
  const [mode, setMode] = useState<"manual" | "automatic">("manual");
  const [cap, setCap] = useState("4");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const max = Number(cap);
  async function start() {
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/v1/runs", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ spec: spec.trim(), mode, max_hands: max, flow, tester }) });
      const body = await response.json();
      if (!response.ok) throw new Error(body.message || `Dispatch failed (HTTP ${response.status}).`);
      const run: components["schemas"]["DesignActionResult"] = body;
      onStarted(run.run_id);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not dispatch the run.");
    } finally { setBusy(false); }
  }

  return <Panel title="Dispatch a feature"><Stack>
    <TextField label="Specification" value={spec} onChange={setSpec} disabled={busy} placeholder="specs/export or https://…" />
    <Field label="Flow" kind="group"><SegmentedControl label="Flow" value={flow} disabled={busy} onChange={v => { setFlow(v); if (v === "direct") setCap("4"); }}
      options={[{ value: "full", label: "Full" }, { value: "direct", label: "Direct" }]} /></Field>
    {flow === "full" && <><Field label="Design approval" kind="group"><SegmentedControl label="Design approval" value={mode} disabled={busy} onChange={setMode}
      options={[{ value: "manual", label: "Manual" }, { value: "automatic", label: "Automatic" }]} /></Field>
    <TextField label="Maximum Hands" type="number" value={cap} onChange={setCap} disabled={busy}
      error={Number.isInteger(max) && max >= 1 && max <= 20 ? undefined : "Choose 1 to 20 Hands."} /></>}
    <Checkbox label="Run Tester" checked={tester} onChange={setTester} disabled={busy} />
    {error && <Banner tone="bad">{error}</Banner>}
    <Row><Button tone="primary" loading={busy} disabled={!spec.trim() || !Number.isInteger(max) || max < 1 || max > 20}
      onClick={() => void start()}>Start run</Button></Row>
  </Stack></Panel>;
}
