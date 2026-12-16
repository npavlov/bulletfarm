import { useState } from "react";
import { removeAutomation, setAutomationEnabled, sweepAutomation } from "../api/automations";
import { problem } from "../api/client";
import { Banner, ConfirmDialog, Stack, Text, useToast } from "../design-system";
import {
  automationKindWords, automationTitle, enableConsequence, runNowConsequence, type AutomationTarget,
} from "./automationWords";

/**
 * Turning an automation on spends tokens and may post to a forge, so it asks
 * first and says what the rule will do. Turning it off applies at once.
 */
export function EnableAutomationDialog({ target, onClose, onEnabled }: { target: AutomationTarget; onClose: () => void; onEnabled: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  async function enable() {
    setBusy(true);
    setError(undefined);
    try {
      await setAutomationEnabled(target.kind, target.order.name, true);
      toast.show("ok", `${automationTitle(target)} enabled.`);
      onEnabled();
      onClose();
    } catch (e) {
      setError(problem(e, "Could not enable the automation."));
      setBusy(false);
    }
  }
  return <ConfirmDialog open title={`Enable ${automationKindWords[target.kind]}?`} confirmLabel="Enable automation" loading={busy}
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void enable()}>
    <Stack>
      <Text>Enable {automationTitle(target)}?</Text>
      <Text variant="muted">{enableConsequence(target.kind, target.order)}</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}

/** Removes the rule's order file. Destroys configuration, so it confirms as danger. */
export function RemoveAutomationDialog({ target, onClose, onRemoved }: { target: AutomationTarget; onClose: () => void; onRemoved: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  async function remove() {
    setBusy(true);
    setError(undefined);
    try {
      await removeAutomation(target.kind, target.order.name);
      toast.show("ok", `${automationTitle(target)} removed.`);
      onRemoved();
      onClose();
    } catch (e) {
      setError(problem(e, "Could not remove the automation."));
      setBusy(false);
    }
  }
  return <ConfirmDialog open tone="danger" title="Remove automation?" confirmLabel="Remove automation" loading={busy}
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void remove()}>
    <Stack>
      <Text>Remove {automationTitle(target)}? Its file {target.order.name} leaves the city's orders/ and the rule stops.</Text>
      <Text variant="muted">{target.kind === "review" ? "Review history" : "QA reports"} stay available.</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}

/**
 * Run now: one sweep of the rule, at once. It spends tokens on every run it
 * starts, so it confirms; the result is a toast naming what happened.
 */
export function RunNowDialog({ target, onClose, onSwept }: { target: AutomationTarget; onClose: () => void; onSwept?: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  async function run() {
    setBusy(true);
    setError(undefined);
    try {
      const result = await sweepAutomation(target.kind, target.order.name);
      const tone = result.status === "paused" ? "bad" : result.status === "started" && result.runs.length > 0 ? "ok" : "idle";
      toast.show(tone, `${automationTitle(target)}: ${result.message}`);
      onSwept?.();
      onClose();
    } catch (e) {
      setError(problem(e, "Could not run the automation."));
      // A failed check is recorded too: the page behind shows it.
      onSwept?.();
      setBusy(false);
    }
  }
  return <ConfirmDialog open title="Run now?" confirmLabel="Run now and spend tokens" loading={busy}
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void run()}>
    <Stack>
      <Text>Run {automationTitle(target)} now?</Text>
      <Text variant="muted">{runNowConsequence(target.kind, target.order)}</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}
