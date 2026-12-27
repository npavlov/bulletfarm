import { useEffect, useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, Dialog, Field, Loader, Stack, TagInput, Text, TextField, useToast } from "../design-system";
import { parseDesign } from "./designPlan";
import { CriteriaFields, ReworkRoundChoice } from "./ReworkScope";
import { criteriaChanges, type CriteriaEdits, type ReworkRound } from "./reworkScopeData";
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
export function ReworkDialog({ run, title = run, full, criteria = [], failing = [], withChecks = false, onClose, onStarted }: {
  run: string;
  title?: string;
  /** Full flow: one agent, the design units it names, or the whole pipeline can take the work. */
  full: boolean;
  /** The run's acceptance criteria, for changing one with the feedback. */
  criteria?: components["schemas"]["RunCriterion"][];
  /** Names of the checks that fail on the published change; offered to go with the feedback. */
  failing?: string[];
  /** Opened to fix those checks: they are chosen and the feedback says so. */
  withChecks?: boolean;
  onClose(): void;
  onStarted(): void;
}) {
  const toast = useToast();
  const planned = usePlannedUnits(run, full);
  const [note, setNote] = useState(withChecks ? "Make the failing checks on the published change pass." : "");
  const [includeChecks, setIncludeChecks] = useState(withChecks);
  const [units, setUnits] = useState<string[]>([]);
  const [round, setRound] = useState<ReworkRound>("full");
  const [edits, setEdits] = useState<CriteriaEdits>({});
  const light = full && round === "light";
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  async function start() {
    if (!note.trim()) {
      setError({ message: "Enter the feedback the run should address." });
      return;
    }
    const changes = criteriaChanges(edits);
    if (!changes) {
      setError({ message: "Enter a new text for each criterion you change." });
      return;
    }
    setBusy(true);
    setError(undefined);
    try {
      await runRequest(runPath(run, "rework"), postJson({
        note,
        ...(light ? { light: true } : units.length ? { units } : {}),
        ...(includeChecks && failing.length ? { failingChecks: true } : {}),
        ...(changes.length ? { criteria: changes } : {}),
      }));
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
    <Button tone="primary" loading={busy} disabled={!note.trim() || (!light && planned === undefined)} onClick={() => void start()}>Send to rework</Button>
  </>}>
    <Stack>
      <Text>{title} returns to implementation with this feedback. Its recorded draft and worktree history are kept. Rework spends tokens.</Text>
      <TextField type="multiline" label="Feedback" value={note} onChange={setNote} required disabled={busy} />
      {failing.length > 0 && <Checkbox label={failing.length === 1 ? "Include the failing check" : `Include the ${failing.length} failing checks`}
        hint={`${failing.slice(0, 5).join(", ")}${failing.length > 5 ? ` and ${failing.length - 5} more` : ""}. The agent gets each one's name, link and the end of its log.`}
        checked={includeChecks} disabled={busy} onChange={setIncludeChecks} />}
      {full && <ReworkRoundChoice value={round} onChange={setRound} disabled={busy} />}
      <CriteriaFields criteria={criteria} edits={edits} onChange={setEdits} disabled={busy} />
      {full && !light && planned === undefined && <Loader label="Reading the design's units" />}
      {full && !light && planned && planned.length > 0 && <Field kind="group" label="Units to rerun" hint="Leave all unchecked for a revised design.">
        <Stack gap={2}>
          {planned.map(unit => <Checkbox key={unit.id} label={unit.title} hint={unit.id} checked={units.includes(unit.id)} disabled={busy}
            onChange={checked => toggle(unit.id, checked)} />)}
        </Stack>
      </Field>}
      {full && !light && planned && planned.length === 0 && <TagInput label="Design units" hint="The design's units could not be read. Enter unit IDs to rerun, or leave empty for a revised design."
        value={units} onChange={setUnits} data />}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </Dialog>;
}
