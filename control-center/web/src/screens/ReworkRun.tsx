import { useEffect, useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, Dialog, Field, Loader, Stack, TagInput, Text, TextField, useToast } from "../design-system";
import { parseDesign } from "./designPlan";
import { postJson, runPath, runRequest } from "./runApi";

type Design = components["schemas"]["DesignActionResult"];
type PlannedUnit = { id: string; title: string };

/** The design's units, for choosing which to rerun. Undefined while reading; empty when the plan is unreadable. */
function usePlannedUnits(run: string, full: boolean): PlannedUnit[] | undefined {
  const [units, setUnits] = useState<PlannedUnit[]>();
  useEffect(() => {
    if (!full) return;
    const controller = new AbortController();
    runRequest<Design>(runPath(run, "design"), { signal: controller.signal })
      .then(design => {
        if (controller.signal.aborted) return;
        const plan = design.content ? parseDesign(design.content).plan : undefined;
        setUnits(plan?.units.map(unit => ({ id: unit.id, title: unit.title })) ?? []);
      })
      .catch(() => { if (!controller.signal.aborted) setUnits([]); });
    return () => controller.abort();
  }, [run, full]);
  return full ? units : [];
}

/**
 * Sends a run back to implementation with the operator's feedback. The dialog's primary button
 * states the consequence, so it is the confirmation. Opened from the run's header.
 */
export function ReworkDialog({ run, title = run, full, onClose, onStarted }: {
  run: string;
  title?: string;
  /** Full flow: the feedback can name the design units to rerun. */
  full: boolean;
  onClose(): void;
  onStarted(): void;
}) {
  const toast = useToast();
  const planned = usePlannedUnits(run, full);
  const [note, setNote] = useState("");
  const [units, setUnits] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  async function start() {
    if (!note.trim()) {
      setError({ message: "Enter the feedback the run should address." });
      return;
    }
    setBusy(true);
    setError(undefined);
    try {
      await runRequest(runPath(run, "rework"), postJson({ note, ...(units.length ? { units } : {}) }));
      toast.show("ok", `${title} returns to implementation with your feedback.`);
      onStarted();
      onClose();
    } catch (e) {
      setError(problem(e, "Could not send the run to rework."));
    } finally {
      setBusy(false);
    }
  }
  const toggle = (id: string, checked: boolean) => setUnits(current => checked ? [...current, id] : current.filter(unit => unit !== id));
  return <Dialog open title="Rework" dismissible={!busy} onClose={onClose} actions={<>
    <Button disabled={busy} onClick={onClose}>Cancel</Button>
    {/* Not before the design's units are read: the unit choice must not be skipped by accident. */}
    <Button tone="primary" loading={busy} disabled={!note.trim() || planned === undefined} onClick={() => void start()}>Send to rework</Button>
  </>}>
    <Stack>
      <Text>{title} returns to implementation with this feedback. Its recorded draft and worktree history are kept. Rework spends tokens.</Text>
      <TextField type="multiline" label="Feedback" value={note} onChange={setNote} required disabled={busy} />
      {full && planned === undefined && <Loader label="Reading the design's units" />}
      {full && planned && planned.length > 0 && <Field kind="group" label="Units to rerun" hint="Leave all unchecked for a revised design.">
        <Stack gap={2}>
          {planned.map(unit => <Checkbox key={unit.id} label={unit.title} hint={unit.id} checked={units.includes(unit.id)} disabled={busy}
            onChange={checked => toggle(unit.id, checked)} />)}
        </Stack>
      </Field>}
      {full && planned && planned.length === 0 && <TagInput label="Design units" hint="The design's units could not be read. Enter unit IDs to rerun, or leave empty for a revised design."
        value={units} onChange={setUnits} data />}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </Dialog>;
}
