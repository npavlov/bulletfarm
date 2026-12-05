import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, KeyValue, PageHeader, Panel, Row, SegmentedControl, Stack, TagInput, TextField } from "../design-system";

type Settings = components["schemas"]["ReviewOrderSettings"];
type Order = components["schemas"]["ReviewOrder"];

interface Props {
  order?: Order;
  busy: boolean;
  error: string;
  onCancel: () => void;
  onSave: (name: string, settings: Settings) => void;
}

const tags = [
  ["authors", "Authors"], ["labels_include", "Include labels"], ["labels_exclude", "Exclude labels"],
  ["target_branches", "Target branch globs"], ["paths", "Changed path globs"],
] as const;
const limits = [
  ["max_reviews_per_sweep", "Reviews per sweep", "5"], ["max_parallel_reviews", "Parallel reviews", "2"],
  ["max_inline_comments", "Inline comments per review", "20"], ["pause_after_failures", "Failures before pausing", "3"],
] as const;

function initialSettings(order?: Order): Settings {
  return {
    forge: order?.forge ?? "github", repository: order?.repository ?? "", mode: order?.mode ?? "report",
    host: order?.host, rig: order?.rig, interval: order?.interval, timeout: order?.timeout,
    description: order?.description, reviewed_label: order?.reviewed_label, filters: order?.filters, caps: order?.caps,
  };
}

export function ReviewOrderEditor({ order, busy, error, onCancel, onSave }: Props) {
  const [name, setName] = useState(order?.name ?? "");
  const [draft, setDraft] = useState(() => initialSettings(order));
  const [step, setStep] = useState(0);
  const [attempted, setAttempted] = useState(false);
  const validName = /^review-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$/.test(name);
  const validRepo = draft.repository.trim().length > 0;
  const set = (values: Partial<Settings>) => setDraft((old) => ({ ...old, ...values }));
  const setFilters = (values: Partial<Settings["filters"]>) => setDraft((old) => ({ ...old, filters: { ...old.filters, ...values } }));
  function save() {
    setAttempted(true);
    if (!validName || !validRepo || busy) return;
    if (!order && step < 2) setStep(step + 1);
    else onSave(name, draft);
  }

  return <Stack>
    <PageHeader title={order ? "Edit watch" : "New Code Review"} />
    {error && <Banner tone="bad" focusOnChange>{error}</Banner>}
    {(order || step === 0) && <Panel title="Repository"><Stack>
      <TextField label="Order name" value={name} onChange={setName} readOnly={!!order} required data
        placeholder="review-widgets" error={attempted && !validName ? "Use review- followed by lowercase letters, numbers or hyphens." : undefined} />
      <SegmentedControl label="Forge" value={draft.forge}
        options={[{ value: "github", label: "GitHub" }, { value: "gitlab", label: "GitLab" }]}
        onChange={(forge) => set({ forge, host: draft.host === draft.forge + ".com" ? undefined : draft.host })} />
      <TextField label="Repository" value={draft.repository} onChange={(repository) => set({ repository })} required data
        placeholder="group/project" error={attempted && !validRepo ? "Enter the repository path." : undefined} />
      <TextField label="Host" value={draft.host ?? ""} onChange={(host) => set({ host })} placeholder={draft.forge + ".com"} data />
      <TextField label="Rig" value={draft.rig ?? ""} onChange={(rig) => set({ rig })} hint="Required in a city with more than one rig." data />
      <TextField label="Description" value={draft.description ?? ""} onChange={(description) => set({ description })} />
    </Stack></Panel>}
    {(order || step === 1) && <><Panel title="Review settings"><Stack>
      <SegmentedControl label="Review mode" value={draft.mode ?? "report"}
        options={[{ value: "report", label: "Report only" }, { value: "post", label: "Post findings" }]}
        onChange={(mode) => set({ mode })} />
      <TextField label="Sweep interval" value={draft.interval ?? ""} placeholder="5m" onChange={(interval) => set({ interval })} data />
      <TextField label="Sweep timeout" value={draft.timeout ?? ""} placeholder="5m" onChange={(timeout) => set({ timeout })} data />
      <TextField label="Reviewed label" value={draft.reviewed_label ?? ""} placeholder="ai-reviewed" onChange={(reviewed_label) => set({ reviewed_label })} />
    </Stack></Panel>
    <Panel title="Filters"><Stack>
      {tags.map(([key, label]) => <TagInput key={key} label={label} data value={draft.filters?.[key] ?? []}
        onChange={(value) => setFilters({ [key]: value })} />)}
      <Checkbox label="Skip drafts" checked={draft.filters?.skip_drafts ?? true} onChange={(skip_drafts) => setFilters({ skip_drafts })} />
      <TextField label="Maximum changed lines" type="number" hint="Zero permits any size." placeholder="0"
        value={String(draft.filters?.max_changed_lines ?? "")}
        onChange={(v) => setFilters({ max_changed_lines: v === "" ? undefined : Number(v) })} />
    </Stack></Panel>
    <Panel title="Limits"><Stack>
      {limits.map(([key, label, placeholder]) => <TextField key={key} label={label} type="number" placeholder={placeholder}
        value={String(draft.caps?.[key] ?? "")}
        onChange={(v) => setDraft((old) => ({ ...old, caps: { ...old.caps, [key]: v === "" ? undefined : Number(v) } }))} />)}
    </Stack></Panel></>}
    {!order && step === 2 && <Panel title="Confirm Code Review"><Stack>
      <KeyValue items={[
        { label: "Order", value: name, data: true },
        { label: "Repository", value: [draft.host || draft.forge + ".com", draft.repository].join("/") },
        ...(draft.rig ? [{ label: "Rig", value: draft.rig }] : []),
        { label: "Review mode", value: draft.mode === "post" ? "Post findings" : "Report only" },
        { label: "Sweep interval", value: draft.interval || "5m" },
        ...tags.filter(([key]) => draft.filters?.[key]?.length).map(([key, label]) => ({ label, value: draft.filters?.[key]?.join(", ") })),
        { label: "Drafts", value: (draft.filters?.skip_drafts ?? true) ? "Skip" : "Include" },
        ...(draft.filters?.max_changed_lines ? [{ label: "Maximum changed lines", value: draft.filters.max_changed_lines }] : []),
        ...limits.filter(([key]) => draft.caps?.[key] != null).map(([key, label]) => ({ label, value: draft.caps?.[key] })),
        ...(draft.timeout ? [{ label: "Sweep timeout", value: draft.timeout }] : []),
        ...(draft.reviewed_label ? [{ label: "Reviewed label", value: draft.reviewed_label }] : []),
        { label: "Initial state", value: "Disabled. Enable this watch from the list when ready." },
      ]} />
    </Stack></Panel>}
    <Row justify="end">
      <Button disabled={busy} onClick={onCancel}>Cancel</Button>
      {!order && step > 0 && <Button disabled={busy} onClick={() => setStep(step - 1)}>Back</Button>}
      <Button tone="primary" loading={busy} onClick={save}>{order ? "Save watch" : step === 2 ? "Create automation" : "Continue"}</Button>
    </Row>
  </Stack>;
}
