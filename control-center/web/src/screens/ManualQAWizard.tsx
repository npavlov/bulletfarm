import { useState } from "react";
import {
  createAutomation, editAutomation, verifyQaAutomation, type QaOrder, type QaSettings, type QaVerifyChange, type QaVerifyResult,
} from "../api/automations";
import { ApiError, problem } from "../api/client";
import {
  Banner, Button, DataTable, Dialog, Disclosure, KeyValue, Link, Loader, Pill, Row, SegmentedControl, Stack, Text, TextField,
  type DataTableColumn,
} from "../design-system";
import {
  changeWord, defaultInterval, everyWords, forgeWord, orderName, repositoryName, repositoryPlaceholder, repositoryProblem, rigNameProblem,
  shortOrderName, validOrderName,
} from "./automationWords";

interface Props {
  /** Edit this rule; left out, the wizard creates a new one. */
  order?: QaOrder;
  onClose: () => void;
  /** After a save. `enable` asks the caller to confirm turning the new rule on. */
  onSaved: (name: string, settings: QaSettings, enable: boolean) => void;
}

const steps = ["Repository", "Schedule", "Verify", "Review and save"] as const;
const verifyStep = steps.indexOf("Verify");

/** One open change in the dry run: what the next check would do with it, and why. */
const verifyColumns: readonly DataTableColumn<QaVerifyChange & { id: string }>[] = [
  { key: "number", label: "Change", render: change => change.url
    ? <Link href={change.url}>#{change.number} {change.title}</Link> : `#${change.number} ${change.title}` },
  { key: "draft", label: "State", hideBelow: "narrow", render: change => change.draft ? "Draft" : "Ready for review" },
  { key: "decision", label: "Next check", render: change => change.decision === "start"
    ? <Pill tone="ok">Starts QA</Pill> : <Pill tone="idle">Skips</Pill> },
  { key: "detail", label: "Why", render: change => change.detail },
];

/** Creates or edits an AI Manual QA automation in a dialog: repository, schedule, then a review of every setting. */
export function ManualQAWizard({ order, onClose, onSaved }: Props) {
  const [typed, setTyped] = useState(order?.name ?? "");
  const [draft, setDraft] = useState<QaSettings>({
    forge: order?.forge ?? "github", repository: order?.repository ?? "", host: order?.host,
    rig: order?.rig, interval: order?.interval, timeout: order?.timeout, description: order?.description,
  });
  const [step, setStep] = useState(0);
  const [attempted, setAttempted] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  // settings: the dry run refused the settings themselves (a repository or rig saving would refuse too), as opposed to
  // a forge or Gas City failure that saving does not depend on.
  const [verified, setVerified] = useState<{
    busy: boolean; result?: QaVerifyResult; error?: { message: string; detail?: string; settings?: boolean };
  }>({ busy: false });
  const name = order?.name ?? orderName("qa", typed);
  const validName = validOrderName("qa", name);
  const repoProblem = repositoryProblem(draft.forge, draft.repository);
  const rigProblem = rigNameProblem(draft.rig);
  const set = (values: Partial<QaSettings>) => setDraft(old => ({ ...old, ...values }));

  function next() {
    setAttempted(true);
    if (step === 0 && (!validName || repoProblem || rigProblem)) return;
    if (step === verifyStep && (verified.busy || verified.error?.settings)) return;
    if (step + 1 === verifyStep) void verify();
    setStep(step + 1);
  }

  /** A dry run of the settings as they stand: reads the forge, starts nothing, saves nothing. */
  async function verify() {
    setVerified({ busy: true });
    try {
      setVerified({ busy: false, result: await verifyQaAutomation(name, { ...draft, repository: draft.repository.trim() }) });
    } catch (e) {
      setVerified({ busy: false, error: { ...problem(e, "Could not verify the automation."), settings: e instanceof ApiError && e.code === "invalid_order" } });
    }
  }

  async function save(enable: boolean) {
    setBusy(true);
    setError(undefined);
    try {
      const settings = { ...draft, repository: draft.repository.trim() };
      if (order) await editAutomation("qa", name, settings);
      else await createAutomation("qa", name, settings);
      onSaved(name, settings, enable);
    } catch (e) {
      setError(problem(e, "Could not save the automation."));
      setBusy(false);
    }
  }

  const last = step === steps.length - 1;
  const repo = repositoryName({ host: draft.host || (draft.forge + ".com"), repository: draft.repository.trim() });
  const actions = <>
    <Button disabled={busy} onClick={onClose}>Cancel</Button>
    {step > 0 && <Button disabled={busy} onClick={() => setStep(step - 1)}>Back</Button>}
    {!last && <Button tone="primary" disabled={step === verifyStep && (verified.busy || !!verified.error?.settings)} onClick={next}>Continue</Button>}
    {last && !order && <Button disabled={busy} onClick={() => void save(true)}>Create and enable…</Button>}
    {last && <Button tone="primary" loading={busy} onClick={() => void save(false)}>{order ? "Save changes" : "Create automation"}</Button>}
  </>;

  return <Dialog open size="lg" title={order ? "Edit automation" : "New AI Manual QA"} onClose={onClose} dismissible={!busy} actions={actions}>
    <Stack>
      <Text variant="small">Step {step + 1} of {steps.length} · {steps[step]}</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      {step === 0 && <Stack>
        {/* The same short name in both: creating asks for it, editing shows it and says it stays. */}
        <TextField label="Name" value={order ? shortOrderName("qa", order.name) : typed} onChange={setTyped} readOnly={!!order} required data
          placeholder="widgets" hint={order
            ? `A rule keeps its name: to rename it, create a new rule and remove this one. Saved as ${name} in the city's orders/.`
            : `Saved as ${name || "qa-<name>"} in the city's orders/.`}
          error={attempted && !validName ? "Use lowercase letters, numbers or hyphens, such as widgets." : undefined} />
        <SegmentedControl label="Forge" value={draft.forge}
          options={[{ value: "github", label: "GitHub" }, { value: "gitlab", label: "GitLab" }]}
          onChange={forge => set({ forge, host: draft.host === draft.forge + ".com" ? undefined : draft.host })} />
        <TextField label="Repository" value={draft.repository} onChange={repository => set({ repository })} required data
          placeholder={repositoryPlaceholder(draft.forge)} error={attempted ? repoProblem : undefined} />
        <TextField label="Host" value={draft.host ?? ""} onChange={host => set({ host })} placeholder={draft.forge + ".com"} data />
        <TextField label="Rig" value={draft.rig ?? ""} onChange={rig => set({ rig })} data error={attempted ? rigProblem : undefined}
          hint="The rig QA runs in. Left empty, the city's only rig is saved; a city with more than one rig needs it." />
        <TextField label="Description" value={draft.description ?? ""} onChange={description => set({ description })} />
      </Stack>}
      {step === 1 && <Stack>
        <Text variant="muted">The rule watches drafts in {draft.repository.trim() || "the repository"}. When an observed draft {changeWord(draft.forge)} becomes ready for review, it starts AI Manual QA of the matching finished feature at its published revision.</Text>
        <TextField label="Check every" value={draft.interval ?? ""} placeholder={defaultInterval} onChange={interval => set({ interval })} data
          hint="How often the rule looks for drafts that became ready, such as 5m or 1h." />
        <Disclosure variant="inline" summary="Limits">
          <TextField label="Check timeout" value={draft.timeout ?? ""} placeholder={defaultInterval} onChange={timeout => set({ timeout })} data />
        </Disclosure>
      </Stack>}
      {step === verifyStep && <Stack>
        <Text variant="muted">A dry run with these settings: it reads the open {changeWord(draft.forge)}s in {repo} on {forgeWord(draft.forge)} and says, for each, whether the next check would start AI Manual QA or why it would skip it. It starts nothing, saves nothing and spends no tokens.</Text>
        {verified.busy && <Loader label="Reading open changes" />}
        {verified.error?.settings && <Banner tone="bad" focusOnChange detail={verified.error.detail}
          action={<Button size="sm" onClick={() => setStep(0)}>Edit settings</Button>}>
          {verified.error.message} Saving would be refused too: fix the setting, then verify again.
        </Banner>}
        {verified.error && !verified.error.settings && <Banner tone="bad" focusOnChange detail={verified.error.detail}
          action={<Button size="sm" onClick={() => void verify()}>Try again</Button>}>
          {verified.error.message} You can still save; the automation checks again on its interval.
        </Banner>}
        {verified.result && <Stack gap={2}>
          <Text>{verified.result.message}</Text>
          {verified.result.changes.length > 0 && <DataTable label={`Dry run of ${name}`} density="compact" columns={verifyColumns}
            rows={verified.result.changes.map(change => ({ ...change, id: String(change.number) }))} />}
          <Row><Button size="sm" disabled={verified.busy} onClick={() => void verify()}>Verify again</Button></Row>
        </Stack>}
      </Stack>}
      {last && <KeyValue items={[
        { label: "Name", value: name, data: true },
        { label: "Repository", value: repo, data: true },
        ...(draft.rig ? [{ label: "Rig", value: draft.rig }] : []),
        { label: "Trigger", value: `A previously observed draft ${changeWord(draft.forge)} becomes ready for review.` },
        { label: "Result", value: "AI Manual QA of the matching finished feature at its published revision." },
        { label: "Check", value: everyWords(draft.interval) },
        ...(draft.timeout ? [{ label: "Check timeout", value: draft.timeout }] : []),
        ...(order ? [] : [{ label: "Initial state", value: "Disabled until you enable it." }]),
      ]} />}
    </Stack>
  </Dialog>;
}
