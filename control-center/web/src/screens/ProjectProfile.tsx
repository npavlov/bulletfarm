import { useEffect, useMemo, useRef, useState } from "react";
import type { components } from "../api/schema";
import { json, problem, requestJSON } from "../api/client";
import { useResource } from "../api/resource";
import {
  Banner, Button, ConfirmDialog, DataTable, Dialog, Disclosure, KeyValue, LogView, Mono, Panel, Pill, Row,
  SegmentedControl, Skeleton, Stack, TagInput, Text, TextField, Timestamp, useToast,
} from "../design-system";
import { plural } from "./format";
import { useReportFreshness } from "./pageFreshness";
import {
  checkOperations, commandRows, formOf, operationHints, profileToml, readProfileToml, sameProfile,
  type ParsedProfile, type ProfileForm, type ProfileOperation,
} from "./profileToml";
import { profileOutcomeWord, profileStateWord } from "./vocabulary";

type Profile = components["schemas"]["ProjectProfile"];
type CommandResult = components["schemas"]["ProfileCommandResult"];
type LocalPath = components["schemas"]["ProfileLocalPath"];

export const profilePath = "/api/v1/profile";
/** While a verification runs, its log is read this often. */
const followInterval = 2_000;

const sourceWords: Record<Profile["source"], string> = {
  draft: "Your saved draft",
  scout: "The setup scout's proposal",
  installed: "The profile in the rig",
  template: "The starting template",
};

function short(digest: string | null | undefined): string {
  return digest ? digest.slice(0, 12) : "";
}

function duration(ms: number): string {
  return ms < 1000 ? `${ms} ms` : `${(ms / 1000).toFixed(ms < 10_000 ? 1 : 0)} s`;
}

/** What the operator does next with the profile on screen, or nothing when gates already run it. */
function nextStep(profile: Profile, running: boolean): { tone: "wait" | "bad" | "idle"; text: string } | undefined {
  const report = profile.verification;
  if (profile.invalid) return { tone: "bad", text: `The profile is invalid: ${profile.invalid}. Edit it to fix it.` };
  if (running) return { tone: "wait", text: "Verification is running. Results appear when every command has finished." };
  if (profile.state === "confirmed") return undefined;
  if (profile.state === "awaiting scout") {
    return { tone: "wait", text: "The setup scout has not proposed a profile yet. It runs while the city is running; you can also edit the draft yourself." };
  }
  if (!report) return { tone: "wait", text: "Verify this profile, then approve it so gates run its commands." };
  if (!report.passed) return { tone: "bad", text: `Verification failed: ${report.failure ?? "a command did not pass"}. Edit the commands, then verify again.` };
  if (report.revision !== profile.rig_revision) {
    return { tone: "wait", text: "The rig moved to a new commit since verification. Verify again before approving." };
  }
  return { tone: "wait", text: "Verification passed on the rig's current commit. Approve the profile so gates run its commands." };
}

/** Edit as a form (languages, areas, commands, local build) or as the profile.toml text; both show the same edits. */
function ProfileEditor({ profile, onSaved, onClose }: { profile: Profile; onSaved: (next: Profile) => void; onClose: () => void }) {
  const [start] = useState(() => {
    const read = readProfileToml(profile.profile).parsed ?? profile.parsed ?? undefined;
    return read ? formOf(read) : undefined;
  });
  const [mode, setMode] = useState<"form" | "toml">(start ? "form" : "toml");
  const [form, setForm] = useState<ProfileForm | undefined>(start);
  // The form as last read from `text`: while the form still matches it, the text (with its comments) is kept.
  const [formBase, setFormBase] = useState<ProfileForm | undefined>(start);
  const [text, setText] = useState(profile.profile);
  const [busy, setBusy] = useState(false);
  const [checked, setChecked] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const reading = useMemo(() => mode === "toml" ? readProfileToml(text) : undefined, [mode, text]);
  const fieldErrors: LocalBuildErrors = form && mode === "form" ? localBuildErrors(form) : {};
  const shownErrors: LocalBuildErrors = checked ? fieldErrors : {};

  /** profile.toml as the operator has it now, whichever view is open. */
  function content(): string {
    if (mode === "toml" || !form) return text;
    return formBase && sameProfile(form, formBase) ? text : profileToml(form);
  }
  function switchTo(next: "form" | "toml") {
    if (next === mode) return;
    if (next === "toml") {
      setText(content());
      setMode("toml");
      return;
    }
    const read = readProfileToml(text).parsed;
    if (!read) return;
    const fresh = formOf(read);
    setForm(fresh);
    setFormBase(fresh);
    setChecked(false);
    setMode("form");
  }
  async function save() {
    if (Object.keys(fieldErrors).length > 0) {
      setChecked(true);
      setError({ message: "A local build needs a start command, a stop command, a ready check and an address. Fill them in, or clear the ready check and the address." });
      return;
    }
    setBusy(true);
    setError(undefined);
    try {
      onSaved(await requestJSON<Profile>(profilePath, json("PUT", { content: content(), sha256: profile.profile_sha256 }), "Could not save the draft."));
    } catch (e) {
      setError(problem(e, "Could not save the draft."));
      setBusy(false);
    }
  }
  const setCommand = (operation: keyof ProfileForm["commands"], value: string) =>
    setForm(current => current && { ...current, commands: { ...current.commands, [operation]: value } });
  const setEnvironment = (name: keyof ProfileForm["environment"], value: string) =>
    setForm(current => current && { ...current, environment: { ...current.environment, [name]: value } });
  const commandField = (operation: ProfileOperation, current: ProfileForm) =>
    <TextField key={operation} data label={`Command: ${operation}`} hint={`${operationHints[operation]} Leave empty if the project has none.`}
      error={shownErrors[operation]} value={current.commands[operation] ?? ""} onChange={value => setCommand(operation, value)} />;
  const formReadable = mode === "form" || Boolean(reading?.parsed);
  const hasLocalBuild = Boolean(form && (form.commands.start || form.commands.stop || form.environment.health || form.environment.url));
  return <Dialog open size="lg" title="Edit project profile" dismissible={!busy} onClose={onClose}
    actions={<>
      <Button disabled={busy} onClick={onClose}>Cancel</Button>
      <Button tone="primary" loading={busy} onClick={() => void save()}>Save draft</Button>
    </>}>
    <Stack>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      <Text variant="muted">Saving keeps a draft. Gates run the confirmed profile until you verify and approve the draft.</Text>
      <SegmentedControl label="Edit as" value={mode} onChange={switchTo} disabled={busy}
        options={[{ value: "form", label: "Form", disabled: !formReadable }, { value: "toml", label: "TOML" }]} />
      {mode === "form" && form && <Stack>
        <Text variant="small">Both views show the same edits. Once you change something here, profile.toml is rewritten without its comments. Per-area commands are kept as they are; edit them as TOML.</Text>
        <TagInput label="Languages" data value={form.languages} hint="Leave empty for a project without source languages."
          onChange={languages => setForm({ ...form, languages })} />
        {Object.entries(form.surfaces).map(([area, paths]) => <TagInput key={area} data label={`Area ${area}: paths`} value={paths}
          hint="Paths or globs relative to the repository root, such as service/**. Add or rename areas as TOML."
          onChange={next => setForm({ ...form, surfaces: { ...form.surfaces, [area]: next } })} />)}
        {commandField("install", form)}
        {checkOperations.map(operation => commandField(operation, form))}
        <Disclosure summary="Local build: start, stop, ready check and address" defaultOpen={hasLocalBuild}>
          <Stack>
            <Text variant="small">Runs the feature's build on this machine, in its own port and data directory, from the run's Local build tab. It needs all four; leave them empty if the project has no local build.</Text>
            {commandField("start", form)}
            {commandField("stop", form)}
            <TextField data label="Ready check" error={shownErrors.health} value={form.environment.health}
              hint={'A command that exits 0 once the local build answers. It gets BF_ENV_URL as well, for example ./scripts/check-ready "$BF_ENV_URL".'}
              onChange={value => setEnvironment("health", value)} />
            <TextField data label="Address" error={shownErrors.url} value={form.environment.url}
              hint="Where the local build serves: http://127.0.0.1:{port}/ with the literal {port}, and an optional path."
              onChange={value => setEnvironment("url", value)} />
          </Stack>
        </Disclosure>
      </Stack>}
      {mode === "toml" && <Stack gap={2}>
        <TextField type="multiline" rows={18} data label="profile.toml" value={text} onChange={setText}
          hint="The complete file. The schema is described in docs/profile.md." />
        {reading?.error && <Text variant="small">The form cannot show this text ({reading.error}). Fix it here, or save it as TOML for the pack to check.</Text>}
      </Stack>}
    </Stack>
  </Dialog>;
}

type LocalBuildErrors = Partial<Record<ProfileOperation | "health" | "url", string>>;

/** The local build's fields that are missing or malformed, by field; none when the form leaves the local build out. */
function localBuildErrors(form: ProfileForm): LocalBuildErrors {
  const health = form.environment.health.trim();
  const url = form.environment.url.trim();
  if (!health && !url) return {};
  const errors: LocalBuildErrors = {};
  if (!form.commands.start?.trim()) errors.start = "A local build needs a start command.";
  if (!form.commands.stop?.trim()) errors.stop = "A local build needs a stop command.";
  if (!health) errors.health = "A local build needs a ready check.";
  if (!url) errors.url = "A local build needs an address.";
  else if (!/^https?:\/\/127\.0\.0\.1:\{port\}(\/\S*)?$/.test(url)) errors.url = "Write http://127.0.0.1:{port}/, with the literal {port} and an optional path.";
  return errors;
}

function VerificationPanel({ profile, running }: { profile: Profile; running: boolean }) {
  const report = profile.verification ?? undefined;
  const run = profile.verification_run ?? undefined;
  const attributed = new Set(report?.commands.flatMap(command => command.dirty) ?? []);
  const unattributed = report?.dirty.filter(path => !attributed.has(path)) ?? [];
  const forOther = run && run.profile_sha256 !== profile.profile_sha256;
  const summary = running ? { word: "Running", tone: "wait" as const }
    : !report ? { word: "Not verified", tone: "idle" as const }
      : report.passed ? { word: "Passed", tone: "ok" as const } : { word: "Failed", tone: "bad" as const };
  return <Panel title="Verification">
    <Stack>
      <KeyValue items={[
        { label: "Result", value: <Pill tone={summary.tone}>{summary.word}</Pill> },
        ...(report ? [{ label: "Checked commit", value: short(report.revision), data: true }] : []),
        ...(run ? [{ label: "Last started", value: <Timestamp value={run.started_at} /> }] : []),
      ]} />
      {report && !report.passed && report.failure && <Banner tone="bad">{report.failure}</Banner>}
      {report && <DataTable<CommandResult & { id: string }> label="Verification results" density="compact"
        rows={report.commands.map(command => ({ ...command, id: command.name }))}
        empty="The profile declares no commands." columns={[
          { key: "name", label: "Command", render: row => <Stack gap={1}>
            <Text as="span">{row.name}</Text><Mono>{row.command}</Mono>
            {row.reason && <Text as="span" variant="small">{row.reason}</Text>}
          </Stack> },
          { key: "outcome", label: "Outcome", render: row => {
            const word = profileOutcomeWord(row.outcome, row.dirty.length > 0);
            return <Pill tone={word.tone}>{word.word}</Pill>;
          } },
          { key: "exit_code", label: "Exit code", numeric: true, render: row => row.exit_code == null ? "None" : String(row.exit_code) },
          { key: "duration_ms", label: "Duration", numeric: true, render: row => duration(row.duration_ms) },
          { key: "dirty", label: "Left changes", render: row => row.dirty.length === 0 ? "None"
            : <Stack gap={1}>{row.dirty.map(path => <Mono key={path}>{path}</Mono>)}</Stack> },
        ]} />}
      {unattributed.length > 0 && <Text>Changed after every command ended: {unattributed.join(", ")}</Text>}
      {!report && !running && <Text variant="muted">No verification matches this profile yet. Verify runs each command in a disposable worktree of the rig's current commit and records its outcome, duration and the files it left changed.</Text>}
      {run && <Stack gap={2}>
        {forOther && <Text variant="small">This log is from a verification of an earlier version ({short(run.profile_sha256)}).</Text>}
        <LogView label="Verification log" lines={run.log ? run.log.trimEnd().split("\n") : []} maxLines={200}
          streaming={running} empty={running ? "Waiting for output." : "No output."} />
      </Stack>}
    </Stack>
  </Panel>;
}

/** What a path of this machine in a command means, and what to write instead. */
const localPathAdvice = "The profile is committed: such a path is published with it and fails on any other machine. "
  + "Name the program alone and run bulletfarm profile verify from a shell that finds it, or use a path inside the repository.";

function ProfileContents({ parsed, localPaths }: { parsed: ParsedProfile; localPaths: LocalPath[] }) {
  const areas = Object.entries(parsed.surfaces).map(([name, paths]) => ({ id: name, name, paths }));
  return <>
    <Panel title="Languages and areas">
      <Stack>
        <KeyValue items={[{ label: "Languages", value: parsed.languages.length ? parsed.languages.join(", ") : "None" }]} />
        <DataTable label="Areas of the repository" density="compact" rows={areas} columns={[
          { key: "name", label: "Area" },
          { key: "paths", label: "Paths", render: row => <Stack gap={1}>{row.paths.map(path => <Mono key={path}>{path}</Mono>)}</Stack> },
        ]} />
      </Stack>
    </Panel>
    <Panel title="Commands">
      <Stack>
        {localPaths.length > 0 && <Text>Some commands name a path of this machine. {localPathAdvice}</Text>}
        <DataTable label="Profile commands" density="compact" rows={commandRows(parsed)}
          empty="No commands. Gates have nothing to run until the profile names at least one."
          columns={[
            { key: "operation", label: "Operation" },
            { key: "scope", label: "Applies to", render: row => row.scope || "Whole project" },
            { key: "command", label: "Command", render: row => <Stack gap={1}>
              <Mono>{row.command}</Mono>
              {localPaths.filter(entry => entry.name === row.name).map(entry =>
                <Text key={entry.path} as="span" variant="small">Path of this machine: {entry.path}</Text>)}
            </Stack> },
          ]} />
      </Stack>
    </Panel>
  </>;
}

/** Settings › Project: the rig's project profile, which every gate runs once confirmed. */
export function ProjectProfile() {
  const toast = useToast();
  const [follow, setFollow] = useState(false);
  const profile = useResource<Profile>(profilePath, { failure: "Could not read the project profile.", interval: follow ? followInterval : 15_000 });
  useReportFreshness([profile], "the project profile could not be read");
  const data = profile.data;
  const running = Boolean(data?.verification_run?.running);
  const [editing, setEditing] = useState(false);
  const [confirm, setConfirm] = useState<"approve" | "discover">();
  const [busy, setBusy] = useState<"verify" | "approve" | "discover">();
  const [error, setError] = useState<{ message: string; detail?: string }>();

  // Tell the operator once a verification they are watching ends.
  const wasRunning = useRef(false);
  useEffect(() => {
    setFollow(running);
    if (wasRunning.current && !running && data) {
      const report = data.verification;
      if (report?.passed) toast.show("ok", "Verification passed.");
      else if (report) toast.show("bad", "Verification failed.", { detail: report.failure ?? undefined });
      else toast.show("idle", "Verification ended without a report; see its log.");
    }
    wasRunning.current = running;
  }, [running, data, toast]);

  async function act(action: "verify" | "approve" | "discover") {
    if (!data) return;
    setBusy(action);
    setError(undefined);
    const failure = action === "verify" ? "Could not start verification." : action === "approve" ? "Could not approve the profile." : "Could not queue the setup scout.";
    try {
      const next = await requestJSON<Profile>(`${profilePath}/${action}`,
        action === "approve" ? json("POST", { sha256: data.profile_sha256 }) : { method: "POST" }, failure);
      profile.setData(next);
      setConfirm(undefined);
      if (action === "verify") toast.show("ok", "Verification started.");
      else if (action === "approve") toast.show("ok", "Profile confirmed. Commit .bulletfarm/profile.toml in the rig.");
      else toast.show("ok", next.message || "Setup scout queued.");
    } catch (e) {
      const reason = problem(e, failure);
      if (action === "verify") toast.show("bad", reason.message, { detail: reason.detail });
      else setError(reason);
    } finally {
      setBusy(undefined);
    }
  }

  if (!data) {
    return profile.error
      ? <Banner tone="bad" detail={profile.error.detail} action={<Button size="sm" onClick={profile.refresh}>Retry</Button>}>{profile.error.message}</Banner>
      : <Skeleton variant="line" lines={6} label="Reading the project profile" />;
  }
  const report = data.verification;
  const localPaths = data.local_paths ?? [];
  const approvable = data.state !== "confirmed" && !running && Boolean(report?.passed) && report?.revision === data.rig_revision;
  const state = profileStateWord(data.state);
  const step = nextStep(data, running);
  const confirmedOther = data.confirmed && data.confirmed.profile_sha256 !== data.profile_sha256 ? data.confirmed : undefined;
  return <Stack>
    <Panel title="Project profile" actions={<Row>
      <Button size="sm" tone="ghost" disabled={Boolean(busy)} onClick={() => { setError(undefined); setConfirm("discover"); }}>Discover again…</Button>
      <Button size="sm" disabled={Boolean(busy)} onClick={() => setEditing(true)}>Edit</Button>
      <Button size="sm" tone={approvable ? "secondary" : "primary"} disabled={running || Boolean(data.invalid) || Boolean(busy)}
        loading={busy === "verify"} onClick={() => void act("verify")}>{running ? "Verifying" : "Verify"}</Button>
      <Button size="sm" tone={approvable ? "primary" : "secondary"} disabled={!approvable || Boolean(busy)}
        onClick={() => { setError(undefined); setConfirm("approve"); }}>Approve…</Button>
    </Row>}>
      <Stack>
        <Text variant="muted">Gates build and check every run with the commands of the confirmed profile. A person reviews, verifies and approves any change to them.</Text>
        <KeyValue items={[
          { label: "State", value: <Pill tone={state.tone}>{state.word}</Pill> },
          { label: "Shown", value: sourceWords[data.source] },
          { label: "Digest", value: short(data.profile_sha256), data: true },
          { label: "Gates run", value: data.confirmed
            ? (confirmedOther ? `The confirmed profile ${short(data.confirmed.profile_sha256)}, not this draft` : "This profile")
            : "No confirmed profile: features cannot start" },
          ...(data.rig_revision ? [{ label: "Rig commit", value: short(data.rig_revision), data: true }] : []),
          ...(data.discovery ? [{ label: "Setup scout", value: data.discovery.candidate
            ? `Proposal ready (${data.discovery.bead_id})` : `Queued as ${data.discovery.bead_id}` }] : []),
        ]} />
        {step && <Banner tone={step.tone}>{step.text}</Banner>}
        <Disclosure summary="profile.toml">
          <Mono variant="block" label="Displayed profile.toml">{data.profile}</Mono>
        </Disclosure>
      </Stack>
    </Panel>
    {data.parsed && <ProfileContents parsed={data.parsed} localPaths={localPaths} />}
    {data.discovery?.summary && <Panel title="What the scout says">
      <Stack>
        <Text variant="muted">Read this before you approve its proposal: tests that already fail or skip themselves are named here.</Text>
        {data.discovery.summary.split(/\n{2,}/).map((part, index) => <Text key={index}>{part}</Text>)}
      </Stack>
    </Panel>}
    {data.discovery?.left_out && <Panel title="CI commands left out">
      <Stack>
        <Text variant="muted">Checks the project's CI runs that the setup scout did not propose. They are not run before the draft is published: add one to the profile to know its result earlier.</Text>
        <DataTable label="Commands the scout left out" density="compact" rows={data.discovery.left_out.map((row, index) => ({ ...row, id: String(index) }))}
          empty="The scout left out no verification command it found in the CI." columns={[
            { key: "command", label: "Command", render: row => <Stack gap={1}><Mono>{row.command}</Mono><Text as="span" variant="small">{row.source}</Text></Stack> },
            { key: "reason", label: "Why" },
          ]} />
      </Stack>
    </Panel>}
    <VerificationPanel profile={data} running={running} />
    {confirmedOther && <Panel title="Confirmed profile">
      <Stack>
        <Text variant="muted">Gates run this profile until you approve the draft above.</Text>
        <Mono variant="block" label="Confirmed profile.toml">{confirmedOther.profile}</Mono>
      </Stack>
    </Panel>}
    {editing && <ProfileEditor profile={data} onClose={() => setEditing(false)} onSaved={next => {
      profile.setData(next);
      setEditing(false);
      toast.show("ok", "Draft saved. Verify it before approving.");
    }} />}
    {confirm === "approve" && report && <ConfirmDialog open title="Approve project profile?" confirmLabel="Approve profile" loading={busy === "approve"}
      onCancel={() => { if (!busy) setConfirm(undefined); }} onConfirm={() => void act("approve")}>
      <Stack>
        <Text>This changes what gates run. Each feature run started on this rig from now on builds and checks with these {plural(report.commands.length, "command")}, verified on commit {short(report.revision)}.</Text>
        <Text>Runs already in progress keep the profile they started with until they finish.</Text>
        {localPaths.length > 0 && <Text>{localPaths.map(entry => `${entry.name} names ${entry.path}`).join(", ")}, a path of this machine. {localPathAdvice}</Text>}
        <Text variant="muted">Approval installs the profile in the rig as .bulletfarm/profile.toml. Commit that file so run worktrees check out the same instructions.</Text>
        {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
    {confirm === "discover" && <ConfirmDialog open title="Discover the profile again?" confirmLabel="Queue setup scout" loading={busy === "discover"}
      onCancel={() => { if (!busy) setConfirm(undefined); }} onConfirm={() => void act("discover")}>
      <Stack>
        <Text>The setup scout, an agent on the cheap tier, inspects the rig's latest commit and proposes a profile with its verification. It spends tokens, and runs while the city is running.</Text>
        {data.source === "draft" && <Text variant="muted">Your saved draft stays on screen instead of the scout's proposal.</Text>}
        {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
  </Stack>;
}
