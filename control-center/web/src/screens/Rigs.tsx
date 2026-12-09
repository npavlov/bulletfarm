import { useState } from "react";
import { json, problem, requestJSON, type Problem } from "../api/client";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import {
  Banner, Button, ConfirmDialog, DataTable, Dialog, Disclosure, EmptyState, Mono, Pill, SegmentedControl, Field, Stack, Text, TextField, useToast,
} from "../design-system";
import { useReportFreshness } from "./pageFreshness";

type Rig = components["schemas"]["Rig"];
type RigList = components["schemas"]["RigList"];
type RigSetup = components["schemas"]["RigSetup"];
type RigAdded = components["schemas"]["RigAdded"];
export type ServiceContext = components["schemas"]["ServiceContext"];

export const serviceContextUrl = "/api/v1/context";

/** How the served rig was chosen, as the rest of a sentence. */
const selectionWords: Record<ServiceContext["rigSelection"], string> = {
  configured: "named when the control center started",
  sole: "the city's only project rig when the control center started",
  none: "",
};

/** The one banner: which rig the panel serves, and that switching means restarting the service. */
function ServingBanner({ context }: { context: ServiceContext }) {
  if (!context.rig) {
    return <Banner tone="wait">No rig is selected, so runs show without their type, source and status. {context.changeRig}</Banner>;
  }
  return <Banner tone="idle">The panel serves {context.rig}, {selectionWords[context.rigSelection]}. {context.changeRig}</Banner>;
}

type Forge = "" | NonNullable<RigSetup["forge"]>;
type RunMode = NonNullable<RigSetup["runMode"]>;

/**
 * Binds a repository with the same non-interactive setup as `bulletfarm rig add --yes`.
 * The dialog's primary button states the consequence, so it is the confirmation.
 */
function AddRigDialog({ onClose, onAdded }: { onClose(): void; onAdded(): void }) {
  const toast = useToast();
  const [path, setPath] = useState("");
  const [name, setName] = useState("");
  const [repository, setRepository] = useState("");
  const [runMode, setRunMode] = useState<RunMode>("manual");
  const [defaultBranch, setDefaultBranch] = useState("");
  const [worktreeBase, setWorktreeBase] = useState("");
  const [forge, setForge] = useState<Forge>("");
  const [host, setHost] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  const absolute = /^(\/|~\/|~$)/.test(path.trim());
  async function add() {
    if (!absolute) {
      setError({ message: "Enter the repository directory as an absolute path, or one under ~/." });
      return;
    }
    const setup: RigSetup = { path: path.trim(), runMode };
    const optional = { name, repository, defaultBranch, worktreeBase, host };
    for (const [key, value] of Object.entries(optional)) if (value.trim()) Object.assign(setup, { [key]: value.trim() });
    if (forge) setup.forge = forge;
    setBusy(true);
    setError(undefined);
    try {
      const added = await requestJSON<RigAdded>("/api/v1/rigs", json("POST", setup), "Could not add the rig.");
      toast.show("ok", added.name ? `Added rig ${added.name}.` : `Added the rig at ${setup.path}.`, added.output ? { detail: added.output } : undefined);
      onAdded();
      onClose();
    } catch (e) {
      setError(problem(e, "Could not add the rig."));
      // A setup that failed after registering leaves the rig bound: show the list as it is.
      onAdded();
    } finally {
      setBusy(false);
    }
  }
  return <Dialog open title="Add rig" size="lg" dismissible={!busy} onClose={onClose} actions={<>
    <Button disabled={busy} onClick={onClose}>Cancel</Button>
    <Button tone="primary" loading={busy} disabled={!path.trim()} onClick={() => void add()}>Bind repository</Button>
  </>}>
    <Stack>
      <Text>Binds a Git repository to the city, as <Mono>bulletfarm rig add --yes</Mono> does: it checks the repository on the forge,
        registers the rig, runs the setup preflight and, for a repository with commits and no project profile, queues the setup
        scout to propose one, which spends tokens. Setup can take a few minutes. Left empty, a setting takes the CLI default.</Text>
      <TextField label="Repository directory" hint="The checkout on this host: an absolute path or one under ~/." value={path} onChange={setPath}
        required disabled={busy} data error={path.trim() && !absolute ? "Use an absolute path or one under ~/." : undefined} />
      <TextField label="Rig name" hint="Default: the checkout directory's name." value={name} onChange={setName} disabled={busy} data />
      <TextField label="Repository on the forge" hint="namespace/project. Default: read from the checkout's origin." value={repository}
        onChange={setRepository} disabled={busy} data />
      <Field kind="group" label="Run mode" hint="Manual waits for a person to approve each design; automatic proceeds when the design review passes.">
        <SegmentedControl<RunMode> label="Run mode" value={runMode} onChange={setRunMode} disabled={busy}
          options={[{ value: "manual", label: "Manual" }, { value: "automatic", label: "Automatic" }]} />
      </Field>
      <Disclosure summary="Branch, worktrees and forge">
        <Stack>
          <TextField label="Default branch" hint="Default: origin's HEAD, else the current branch." value={defaultBranch} onChange={setDefaultBranch} disabled={busy} data />
          <TextField label="Worktree base" hint="Where run worktrees go, outside the rig. Default: the city's worktrees/<rig name>." value={worktreeBase}
            onChange={setWorktreeBase} disabled={busy} data />
          <Field kind="group" label="Forge" hint="Default: read from the checkout's origin, else GitHub.">
            <SegmentedControl<Forge> label="Forge" value={forge} onChange={setForge} disabled={busy}
              options={[{ value: "", label: "From origin" }, { value: "github", label: "GitHub" }, { value: "gitlab", label: "GitLab" }]} />
          </Field>
          <TextField label="Forge host" hint="For a self-hosted forge. Default: origin's host, else github.com or gitlab.com." value={host}
            onChange={setHost} disabled={busy} data />
        </Stack>
      </Disclosure>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </Dialog>;
}

/** Says what removing a rig detaches and what stays on disk, then runs `bulletfarm rig remove`. */
function RemoveRigDialog({ rig, city, onClose, onRemoved }: { rig: Rig; city: string; onClose(): void; onRemoved(): void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  async function remove() {
    setBusy(true);
    setError(undefined);
    try {
      await requestJSON(`/api/v1/rigs/${encodeURIComponent(rig.name)}`, { method: "DELETE" }, "Could not remove the rig.");
      toast.show("ok", `Removed rig ${rig.name}. Its checkout, bead store and worktrees are still on disk.`);
      onRemoved();
      onClose();
    } catch (e) {
      setError(problem(e, "Could not remove the rig."));
    } finally {
      setBusy(false);
    }
  }
  return <ConfirmDialog open tone="danger" title="Remove rig?" confirmLabel="Remove rig" loading={busy}
    onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void remove()}>
    <Stack>
      <Text>Remove {rig.name} from {city || "the city"}? Bullet Farm stops working on it: its binding in the city and its settings
        (default branch, worktree base, forge, repository, run mode) are removed.</Text>
      <Text>Kept on disk: the checkout at <Mono>{rig.path}</Mono>, its bead store with the run history, and its run worktrees.
        Adding the repository again binds them back.</Text>
      {rig.served && <Text>The panel serves this rig: its views stay empty until the control center is restarted with another rig.</Text>}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}

/** Settings › Rigs: the repositories bound to the city, added and removed with the CLI's own rig verb. */
export function Rigs({ adding, onAddClose }: { adding: boolean; onAddClose(): void }) {
  const rigs = useResource<RigList>("/api/v1/rigs", { failure: "Could not list the city's rigs." });
  const context = useResource<ServiceContext>(serviceContextUrl, { interval: 0, failure: "Could not read which rig the panel serves." });
  useReportFreshness([rigs], "rigs could not be read");
  const [removing, setRemoving] = useState<Rig>();
  const list = rigs.data?.rigs.map(rig => ({ ...rig, id: rig.name }));
  return <Stack>
    {rigs.error && !list
      ? <Banner tone="bad" detail={rigs.error.detail} action={<Button size="sm" onClick={rigs.refresh}>Retry</Button>}>{rigs.error.message}</Banner>
      : context.data && <ServingBanner context={context.data} />}
    {list?.length === 0
      ? <EmptyState title="No rigs" icon="more">A rig is a Git repository Bullet Farm works on. Choose Add rig to bind one to the city.</EmptyState>
      : (list || !rigs.error) && <DataTable label="Rigs" density="compact" loading={!list} rows={list ?? []}
        defaultSort={{ key: "name", direction: "ascending" }} columns={[
          { key: "name", label: "Name", sortable: true, render: rig => <Stack gap={1}>
            <Text as="span">{rig.name}</Text>
            {rig.served && <Pill tone="ok">Served here</Pill>}
          </Stack> },
          { key: "path", label: "Checkout", render: rig => <Mono>{rig.path}</Mono> },
          { key: "defaultBranch", label: "Default branch", hideBelow: "narrow", render: rig => rig.defaultBranch ? <Mono>{rig.defaultBranch}</Mono> : "Not recorded" },
          { key: "state", label: "State", render: rig => rig.suspended ? <Pill tone="idle">Suspended</Pill> : <Pill tone="ok">Bound</Pill> },
          { key: "actions", label: "Actions", render: rig => <Button size="sm" tone="danger" onClick={() => setRemoving(rig)}>Remove…</Button> },
        ]} />}
    {adding && <AddRigDialog onClose={onAddClose} onAdded={rigs.refresh} />}
    {removing && <RemoveRigDialog rig={removing} city={rigs.data?.cityName ?? ""} onClose={() => setRemoving(undefined)} onRemoved={rigs.refresh} />}
  </Stack>;
}
