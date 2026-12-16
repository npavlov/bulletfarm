import { useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { Banner, ConfirmDialog, Stack, Text, useToast } from "../design-system";
import { runPath, runRequest } from "./runApi";
import { commits, type UpdateStatus } from "./updateStatus";

type Result = components["schemas"]["RunUpdateResult"];

/**
 * Confirms and starts an update of a finished run from its target branch.
 * Says what happens to the published change, and when tokens are spent.
 */
export function UpdateRunDialog({ id, title, direct, status, onClose, onUpdated }: {
  id: string;
  /** The run's name as the operator reads it. */
  title: string;
  /** Direct flow: Solo resolves a conflict, not the Integrator. */
  direct: boolean;
  status: UpdateStatus;
  onClose(): void;
  onUpdated(): void;
}) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  async function run() {
    setBusy(true);
    setError(undefined);
    try {
      const result = await runRequest<Result>(runPath(id, "update"), { method: "POST" });
      toast.show("ok", `Updating ${title}: ${result.summary}.`);
      onUpdated();
      onClose();
    } catch (err) {
      setError(problem(err, "Could not update the run."));
    } finally {
      setBusy(false);
    }
  }
  return <ConfirmDialog open loading={busy} title={`Update from ${status.target}?`} confirmLabel={`Update from ${status.target}`}
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void run()}>
    <Stack>
      <Text>{title} is {commits(status.behind ?? 0)} behind {status.target}. The update merges them into the run&apos;s branch,
        runs the project&apos;s checks on the result and then pushes it to the same pull or merge request. Nothing already published is rewritten.</Text>
      {status.profileChange === "incoming" && <Text>The run gets the newly approved project profile; its checks run from now on.</Text>}
      <Text>This can spend tokens: when {status.target} conflicts with the run, {direct ? "Solo" : "the Integrator"} resolves the merge. A clean merge needs no agent.</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}
