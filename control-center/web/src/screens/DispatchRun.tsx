import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, Field, Panel, Row, SegmentedControl, Stack, TextField } from "../design-system";

export function DispatchRun({ onStarted }: { onStarted: (id: string) => void }) {
  const [spec, setSpec] = useState("");
  const [flow, setFlow] = useState<"full" | "direct">("full");
  const [tester, setTester] = useState(true);
  const [mode, setMode] = useState<"manual" | "automatic">("manual");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function start() {
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/v1/runs", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ spec: spec.trim(), mode, flow, ...(flow === "direct" && { tester }) }) });
      const body = await response.json();
      if (!response.ok) throw new Error(body.message || `Dispatch failed (HTTP ${response.status}).`);
      const run: components["schemas"]["DesignActionResult"] = body;
      onStarted(run.run_id);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not start the feature.");
    } finally { setBusy(false); }
  }

  return <Panel title="Dispatch a feature"><Stack>
    <TextField label="Specification" value={spec} onChange={setSpec} disabled={busy} placeholder="specs/export or https://…" />
    <Field label="Flow" kind="group" hint={flow === "full"
      ? "The Architect assigns specialists and selects testing for each part of the design."
      : "Solo implements the spec directly."}><SegmentedControl label="Flow" value={flow} disabled={busy} onChange={setFlow}
      options={[{ value: "full", label: "Full" }, { value: "direct", label: "Direct" }]} /></Field>
    {flow === "full" && <Field label="Design approval" kind="group"><SegmentedControl label="Design approval" value={mode} disabled={busy} onChange={setMode}
      options={[{ value: "manual", label: "Manual" }, { value: "automatic", label: "Automatic" }]} /></Field>}
    {flow === "direct" && <Checkbox label="Run Tester" checked={tester} onChange={setTester} disabled={busy} />}
    {error && <Banner tone="bad">{error}</Banner>}
    <Row><Button tone="primary" loading={busy} disabled={!spec.trim()}
      onClick={() => void start()}>Start feature</Button></Row>
  </Stack></Panel>;
}
