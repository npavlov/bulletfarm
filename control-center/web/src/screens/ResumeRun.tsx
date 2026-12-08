import { useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { Banner, ConfirmDialog, Stack, Text, useToast } from "../design-system";
import { runPath, runRequest } from "./runApi";

type Resume = components["schemas"]["RunResume"];
type Result = components["schemas"]["DesignActionResult"];

/**
 * Confirms and resumes one feature run: finish starting a run dispatch
 * recorded, or continue a failed step with its remaining work. States what
 * resuming does and whether it spends tokens before anything starts.
 */
export function ResumeRunDialog({ id, title, resume, onClose, onResumed }: {
  id: string;
  /** The run's name as the operator reads it. */
  title: string;
  /** What the server says resuming does now. */
  resume: Resume;
  onClose(): void;
  onResumed?(result: Result): void;
}) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  const failedStep = resume.resumeStep !== "start";
  async function run() {
    setBusy(true);
    setError(undefined);
    try {
      const result = await runRequest<Result>(runPath(id, "resume"), { method: "POST" });
      toast.show("ok", `Resumed ${title}.${result.summary ? ` Now ${result.summary}.` : ""}`);
      onResumed?.(result);
      onClose();
    } catch (err) {
      setError(problem(err, "Could not resume the run."));
    } finally {
      setBusy(false);
    }
  }
  return <ConfirmDialog open loading={busy} title="Resume this run?" confirmLabel="Resume run"
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void run()}>
    <Stack>
      <Text>{resume.summary}</Text>
      <Text>{resume.spendsTokens ? "This spends tokens: an agent works on the run." : "This spends no tokens: no agent works on the run."}</Text>
      <Text variant="muted">{failedStep
        ? "Fix the cause the gate error names first, or the step fails again. The run keeps its branch, worktree and finished work."
        : "The run keeps its recorded spec, flow and starting commit."}</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}
