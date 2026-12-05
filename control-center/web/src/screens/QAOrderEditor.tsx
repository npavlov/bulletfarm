import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, KeyValue, PageHeader, Panel, Row, SegmentedControl, Stack, TextField } from "../design-system";

type Settings = components["schemas"]["QaOrderSettings"];
type Order = components["schemas"]["QaOrder"];

interface Props {
  order?: Order;
  busy: boolean;
  error: string;
  onCancel: () => void;
  onSave: (name: string, settings: Settings) => void;
}

export function QAOrderEditor({ order, busy, error, onCancel, onSave }: Props) {
  const [name, setName] = useState(order?.name ?? "");
  const [draft, setDraft] = useState<Settings>({
    forge: order?.forge ?? "github", repository: order?.repository ?? "", host: order?.host,
    rig: order?.rig, interval: order?.interval, timeout: order?.timeout, description: order?.description,
  });
  const [confirmed, setConfirmed] = useState(false);
  const [attempted, setAttempted] = useState(false);
  const validName = /^qa-[a-z0-9]([a-z0-9-]{0,55}[a-z0-9])?$/.test(name);
  const validRepo = draft.repository.trim().length > 0;
  const set = (values: Partial<Settings>) => setDraft(old => ({ ...old, ...values }));
  function save() {
    setAttempted(true);
    if (!validName || !validRepo || busy) return;
    if (!order && !confirmed) setConfirmed(true);
    else onSave(name, draft);
  }
  return <Stack>
    <PageHeader title={order ? "Edit QA automation" : "New AI Manual QA"} />
    {error && <Banner tone="bad" focusOnChange>{error}</Banner>}
    {(!confirmed || order) && <Panel title="Repository and rig"><Stack>
      <TextField label="Order name" value={name} onChange={setName} readOnly={!!order} required data
        placeholder="qa-widgets" error={attempted && !validName ? "Use qa- followed by lowercase letters, numbers or hyphens." : undefined} />
      <SegmentedControl label="Forge" value={draft.forge}
        options={[{ value: "github", label: "GitHub" }, { value: "gitlab", label: "GitLab" }]}
        onChange={forge => set({ forge, host: draft.host === draft.forge + ".com" ? undefined : draft.host })} />
      <TextField label="Repository" value={draft.repository} onChange={repository => set({ repository })} required data
        placeholder="group/project" error={attempted && !validRepo ? "Enter the repository path." : undefined} />
      <TextField label="Host" value={draft.host ?? ""} onChange={host => set({ host })} placeholder={draft.forge + ".com"} data />
      <TextField label="Rig" value={draft.rig ?? ""} onChange={rig => set({ rig })} hint="Required in a city with more than one rig." data />
      <TextField label="Description" value={draft.description ?? ""} onChange={description => set({ description })} />
      <TextField label="Polling interval" value={draft.interval ?? ""} placeholder="5m" onChange={interval => set({ interval })} data />
      <TextField label="Polling timeout" value={draft.timeout ?? ""} placeholder="5m" onChange={timeout => set({ timeout })} data />
    </Stack></Panel>}
    {confirmed && !order && <Panel title="Confirm AI Manual QA"><Stack>
      <KeyValue items={[
        { label: "Order", value: name, data: true },
        { label: "Repository", value: [draft.host || draft.forge + ".com", draft.repository].join("/") },
        ...(draft.rig ? [{ label: "Rig", value: draft.rig }] : []),
        { label: "Trigger", value: "A previously observed draft PR/MR becomes ready for review." },
        { label: "Result", value: "Manual QA of the matching finished feature at its pinned published revision." },
        { label: "Polling interval", value: draft.interval || "5m" },
        { label: "Initial state", value: "Disabled. Enable this automation from the list when ready." },
      ]} />
    </Stack></Panel>}
    <Row justify="end">
      <Button disabled={busy} onClick={onCancel}>Cancel</Button>
      {confirmed && !order && <Button disabled={busy} onClick={() => setConfirmed(false)}>Back</Button>}
      <Button tone="primary" loading={busy} onClick={save}>{order ? "Save automation" : confirmed ? "Create automation" : "Continue"}</Button>
    </Row>
  </Stack>;
}
