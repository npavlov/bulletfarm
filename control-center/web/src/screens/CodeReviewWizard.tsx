import { useState } from "react";
import {
  createAutomation, editAutomation, previewReviewSettings, type ReviewOrder, type ReviewPreview, type ReviewSettings,
} from "../api/automations";
import { problem } from "../api/client";
import {
  Banner, Button, Checkbox, Dialog, Disclosure, KeyValue, Link, Loader, Row, SegmentedControl, Stack, TagInput, Text, TextField,
} from "../design-system";
import {
  changeWord, defaultInterval, everyWords, forgeWord, orderName, repositoryName, repositoryPlaceholder, repositoryProblem, reviewModeWords, shortOrderName,
  validOrderName,
} from "./automationWords";

interface Props {
  /** Edit this rule; left out, the wizard creates a new one. */
  order?: ReviewOrder;
  onClose: () => void;
  /** After a save. `enable` asks the caller to confirm turning the new rule on. */
  onSaved: (name: string, settings: ReviewSettings, enable: boolean) => void;
}

const tags = [
  ["authors", "Authors"], ["labels_include", "Include labels"], ["labels_exclude", "Exclude labels"],
  ["target_branches", "Target branch globs"], ["paths", "Changed path globs"],
] as const;
const limits = [
  ["max_reviews_per_sweep", "Reviews per check", "Leave empty for 5."], ["max_parallel_reviews", "Parallel reviews", "Leave empty for 2."],
  ["max_inline_comments", "Inline comments per review", "The most severe first; the rest go into the summary, one line each. 0 posts a summary only. Leave empty for 5."],
  ["pause_after_failures", "Failures before pausing", "Leave empty for 3."],
] as const;
const steps = ["Repository", "What to review", "How to review", "Verify", "Review and save"] as const;
const verifyStep = steps.indexOf("Verify");

function initialSettings(order?: ReviewOrder): ReviewSettings {
  return {
    forge: order?.forge ?? "github", repository: order?.repository ?? "", mode: order?.mode ?? "report",
    host: order?.host, rig: order?.rig, interval: order?.interval, timeout: order?.timeout,
    description: order?.description, reviewed_label: order?.reviewed_label, filters: order?.filters, caps: order?.caps,
  };
}

/** Creates or edits a Code Review automation in a dialog, one step at a time, ending in a review of every setting. */
export function CodeReviewWizard({ order, onClose, onSaved }: Props) {
  const [typed, setTyped] = useState(order?.name ?? "");
  const [draft, setDraft] = useState(() => initialSettings(order));
  const [step, setStep] = useState(0);
  const [attempted, setAttempted] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const [preview, setPreview] = useState<{ busy: boolean; result?: ReviewPreview; error?: { message: string; detail?: string } }>({ busy: false });
  const name = order?.name ?? orderName("review", typed);
  const validName = validOrderName("review", name);
  const repoProblem = repositoryProblem(draft.forge, draft.repository);
  const startsPosting = Boolean(order) && order?.mode !== "post" && draft.mode === "post";
  const set = (values: Partial<ReviewSettings>) => setDraft(old => ({ ...old, ...values }));
  const setFilters = (values: Partial<NonNullable<ReviewSettings["filters"]>>) => setDraft(old => ({ ...old, filters: { ...old.filters, ...values } }));

  function next() {
    setAttempted(true);
    if (step === 0 && (!validName || repoProblem)) return;
    if (step + 1 === verifyStep) void verify();
    setStep(step + 1);
  }

  /** A dry run of the settings as they stand: free, starts nothing, saves nothing. */
  async function verify() {
    setPreview({ busy: true });
    try {
      setPreview({ busy: false, result: await previewReviewSettings(name, { ...draft, repository: draft.repository.trim() }) });
    } catch (e) {
      setPreview({ busy: false, error: problem(e, "Could not preview the automation.") });
    }
  }

  async function save(enable: boolean) {
    setBusy(true);
    setError(undefined);
    try {
      const settings = { ...draft, repository: draft.repository.trim() };
      if (order) await editAutomation("review", name, settings);
      else await createAutomation("review", name, settings);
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
    {!last && <Button tone="primary" onClick={next}>Continue</Button>}
    {last && !order && <Button disabled={busy} onClick={() => void save(true)}>Create and enable…</Button>}
    {last && <Button tone="primary" loading={busy} onClick={() => void save(false)}>
      {order ? (startsPosting ? "Save and post findings" : "Save changes") : "Create automation"}
    </Button>}
  </>;

  return <Dialog open size="lg" title={order ? "Edit automation" : "New Code Review"} onClose={onClose} dismissible={!busy} actions={actions}>
    <Stack>
      <Text variant="small">Step {step + 1} of {steps.length} · {steps[step]}</Text>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      {step === 0 && <Stack>
        {/* The same short name in both: creating asks for it, editing shows it and says it stays. */}
        <TextField label="Name" value={order ? shortOrderName("review", order.name) : typed} onChange={setTyped} readOnly={!!order} required data
          placeholder="widgets" hint={order
            ? `A rule keeps its name: to rename it, create a new rule and remove this one. Saved as ${name} in the city's orders/.`
            : `Saved as ${name || "review-<name>"} in the city's orders/.`}
          error={attempted && !validName ? "Use lowercase letters, numbers or hyphens, such as widgets." : undefined} />
        <SegmentedControl label="Forge" value={draft.forge}
          options={[{ value: "github", label: "GitHub" }, { value: "gitlab", label: "GitLab" }]}
          onChange={forge => set({ forge, host: draft.host === draft.forge + ".com" ? undefined : draft.host })} />
        <TextField label="Repository" value={draft.repository} onChange={repository => set({ repository })} required data
          placeholder={repositoryPlaceholder(draft.forge)} error={attempted ? repoProblem : undefined} />
        <TextField label="Host" value={draft.host ?? ""} onChange={host => set({ host })} placeholder={draft.forge + ".com"} data />
        <TextField label="Rig" value={draft.rig ?? ""} onChange={rig => set({ rig })} hint="Required in a city with more than one rig." data />
        <TextField label="Description" value={draft.description ?? ""} onChange={description => set({ description })} />
      </Stack>}
      {step === 1 && <Stack>
        <Text variant="muted">Every new or updated {draft.forge === "gitlab" ? "merge request" : "pull request"} that matches all of these is reviewed. Leave a list empty to accept any value.</Text>
        {tags.map(([key, label]) => <TagInput key={key} label={label} data value={draft.filters?.[key] ?? []}
          onChange={value => setFilters({ [key]: value })} />)}
        <Checkbox label="Skip drafts" checked={draft.filters?.skip_drafts ?? true} onChange={skip_drafts => setFilters({ skip_drafts })} />
        <TextField label="Maximum changed lines" type="number" hint="Zero or empty permits any size."
          value={String(draft.filters?.max_changed_lines ?? "")}
          onChange={v => setFilters({ max_changed_lines: v === "" ? undefined : Number(v) })} />
      </Stack>}
      {step === 2 && <Stack>
        <SegmentedControl label="Findings" value={draft.mode ?? "report"}
          options={[{ value: "report", label: "Report only" }, { value: "post", label: "Post findings" }]}
          onChange={mode => set({ mode })} />
        <Text variant="muted">{draft.mode === "post"
          ? `Verified findings are posted to ${forgeWord(draft.forge)} as review comments.`
          : "Findings are recorded in the review history; nothing is posted."}</Text>
        <TextField label="Check every" value={draft.interval ?? ""} onChange={interval => set({ interval })} data
          hint={`How often the rule looks for eligible changes, such as 10m or 1h. Leave empty for every ${defaultInterval}.`} />
        <TextField label="Reviewed label" value={draft.reviewed_label ?? ""} onChange={reviewed_label => set({ reviewed_label })} data
          hint="Changes carrying this label are skipped; in Post findings mode it is added after posting. Leave empty for ai-reviewed." />
        <Disclosure variant="inline" summary="Limits">
          {limits.map(([key, label, hint]) => <TextField key={key} label={label} type="number" hint={hint}
            value={String(draft.caps?.[key] ?? "")}
            onChange={v => setDraft(old => ({ ...old, caps: { ...old.caps, [key]: v === "" ? undefined : Number(v) } }))} />)}
          <TextField label="Check timeout" value={draft.timeout ?? ""} onChange={timeout => set({ timeout })} data
            hint={`How long one check may run. Leave empty for ${defaultInterval}.`} />
        </Disclosure>
      </Stack>}
      {step === verifyStep && <Stack>
        <Text variant="muted">A dry run with these settings: it reads {repo} on {forgeWord(draft.forge)} and lists the {changeWord(draft.forge)}s the next check would review. It starts nothing, saves nothing and spends no tokens.</Text>
        {preview.busy && <Loader label="Reading open changes" />}
        {preview.error && <Banner tone="bad" focusOnChange detail={preview.error.detail}
          action={<Button size="sm" onClick={() => void verify()}>Try again</Button>}>
          {preview.error.message} You can still save; the automation checks again on its interval.
        </Banner>}
        {preview.result && <Stack gap={2}>
          <Text>{preview.result.reason || (preview.result.changes.length === 0
            ? `No open ${changeWord(draft.forge)} matches these settings right now.`
            : `The next check would review ${preview.result.changes.length} ${preview.result.changes.length === 1 ? changeWord(draft.forge) : changeWord(draft.forge) + "s"}:`)}</Text>
          {preview.result.changes.map(change => <Text key={change.number} as="div">
            {change.url ? <Link href={change.url}>#{change.number} {change.title}</Link> : `#${change.number} ${change.title}`}
          </Text>)}
          <Row><Button size="sm" disabled={preview.busy} onClick={() => void verify()}>Preview again</Button></Row>
        </Stack>}
      </Stack>}
      {last && <Stack>
        {startsPosting && <Banner tone="wait">Saving starts posting findings to {forgeWord(draft.forge)} for {repo}.</Banner>}
        <KeyValue items={[
          { label: "Name", value: name, data: true },
          { label: "Repository", value: repo, data: true },
          ...(draft.rig ? [{ label: "Rig", value: draft.rig }] : []),
          { label: "Findings", value: reviewModeWords(draft.mode) },
          { label: "Check", value: everyWords(draft.interval) },
          ...tags.filter(([key]) => draft.filters?.[key]?.length).map(([key, label]) => ({ label, value: draft.filters?.[key]?.join(", ") })),
          { label: "Drafts", value: (draft.filters?.skip_drafts ?? true) ? "Skip" : "Include" },
          ...(draft.filters?.max_changed_lines ? [{ label: "Maximum changed lines", value: draft.filters.max_changed_lines }] : []),
          ...limits.filter(([key]) => draft.caps?.[key] != null).map(([key, label]) => ({ label, value: draft.caps?.[key] })),
          ...(draft.timeout ? [{ label: "Check timeout", value: draft.timeout }] : []),
          ...(draft.reviewed_label ? [{ label: "Reviewed label", value: draft.reviewed_label }] : []),
          ...(order ? [] : [{ label: "Initial state", value: "Disabled until you enable it." }]),
        ]} />
      </Stack>}
    </Stack>
  </Dialog>;
}
