import { useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { Banner, Button, ConfirmDialog, Row, Stack, Text, TextField, useToast } from "../design-system";
import { postJson, runPath, runRequest } from "./runApi";
import { humanize } from "./runWords";

type Gate = components["schemas"]["RunGate"];
type Result = components["schemas"]["GateActionResult"];

function gateName(gate: Gate): string {
  return `the ${gate.step} gate${gate.unit ? ` for unit ${gate.unit}` : ""}, attempt ${gate.attempt}`;
}

/** Retry or skip a gate that waits for the operator. Both confirm; the result is a toast. */
export function GateActions({ run, gate, onChange }: { run: string; gate: Gate; onChange: () => void }) {
  const toast = useToast();
  const [confirming, setConfirming] = useState<"retry" | "skip">();
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  const name = gateName(gate);
  async function apply(action: "retry" | "skip") {
    if (!gate.controlId || busy) return;
    setBusy(true);
    setError(undefined);
    try {
      const url = runPath(run, `gates/${encodeURIComponent(gate.controlId)}/${action}`);
      const out = await runRequest<Result>(url, action === "skip" ? postJson({ reason }) : { method: "POST" });
      toast.show("ok", `${action === "skip" ? "Skipped" : "Retried"} ${name}: ${humanize(out.outcome).toLowerCase() || "recorded"}.`);
      setConfirming(undefined);
      setReason("");
      onChange();
    } catch (err) {
      setError(problem(err, "Could not update the gate."));
    } finally { setBusy(false); }
  }
  if (!gate.controlId) return null;
  const close = () => { if (!busy) { setConfirming(undefined); setError(undefined); } };
  return <Stack>
    <Row>
      <Button size="sm" disabled={busy} onClick={() => setConfirming("retry")}>Retry gate…</Button>
      <Button size="sm" tone="danger" disabled={busy} onClick={() => setConfirming("skip")}>Skip gate…</Button>
    </Row>
    {confirming === "retry" && <ConfirmDialog open title="Retry this gate?" confirmLabel="Retry gate" loading={busy}
      onCancel={close} onConfirm={() => void apply("retry")}>
      <Stack>
        <Text>Retry {name}? The project profile's check runs again and may re-engage the agent, which spends tokens.</Text>
        {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
    {confirming === "skip" && <ConfirmDialog open tone="danger" title="Skip this gate?" confirmLabel="Record skip" loading={busy}
      onCancel={close} onConfirm={() => {
        if (reason.trim()) void apply("skip"); else setError({ message: "Enter a reason for skipping this verification." });
      }}>
      <Stack>
        <Text>Skip {name}? A skipped verification prevents this run from publishing a draft.</Text>
        <TextField label="Reason for skipping" value={reason} onChange={text => { setReason(text); setError(undefined); }} />
        {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
  </Stack>;
}
