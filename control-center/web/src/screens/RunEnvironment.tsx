import { useEffect, useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { isLocalOrigin } from "../api/localOrigin";
import { useResource } from "../api/resource";
import { Banner, Button, ConfirmDialog, KeyValue, Loader, LogView, Panel, Pill, Row, Stack, Text, useToast } from "../design-system";
import { profilePath } from "./ProjectProfile";
import { confirmedEnvironment } from "./profileToml";
import { runPath, runRequest } from "./runApi";
import { environmentWords, humanize } from "./runWords";

type Preview = components["schemas"]["RunEnvironment"];
type Profile = components["schemas"]["ProjectProfile"];

/** Why the confirmed profile cannot start a local build, and what to do about it. */
const unavailableWords = {
  unconfirmed: "The rig has no confirmed project profile yet, so there is nothing to start. Review, verify and approve the profile in Settings › Project.",
  "no-environment": "The confirmed project profile does not describe a local build. Add its start and stop commands, a ready check and an address in Settings › Project, then verify and approve the profile.",
  unreadable: "The confirmed project profile could not be read here. Check it in Settings › Project.",
} as const;

/** The feature's local build in an isolated environment: the Local build tab. */
export function RunEnvironment({ run, title = run, finished = false, offer, offerError }: {
  run: string;
  title?: string;
  /** The run is closed: whether it still has a local build is the server's to say. */
  finished?: boolean;
  /** A finished run's local build: undefined while it is read. */
  offer?: components["schemas"]["RunOffer"];
  /** The offer could not be read; Start then says itself why it cannot run. */
  offerError?: unknown;
}) {
  const toast = useToast();
  const [preview, setPreview] = useState<Preview>();
  const [error, setError] = useState<Problem>();
  const [pending, setPending] = useState<"PUT" | "DELETE">();
  const [confirmStop, setConfirmStop] = useState(false);
  const [revision, setRevision] = useState(0);
  // The pack refuses to start a local build the confirmed profile does not describe: say so instead of offering Start.
  const profile = useResource<Profile>(profilePath, { failure: "Could not read the project profile." });
  const setup = profile.data ? confirmedEnvironment(profile.data) : undefined;
  const unavailable = setup && !setup.ready ? setup.reason : undefined;
  const refused = finished && offer && !offer.available ? offer.reason || "no reason was given" : undefined;
  const asking = finished && !offer && !offerError;
  useEffect(() => {
    if (pending) return;
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    async function refresh() {
      try {
        const data = await runRequest<Preview>(runPath(run, "environment"), { signal: controller.signal });
        if (!controller.signal.aborted) { setPreview(data); setError(undefined); }
      } catch (err) {
        if (!controller.signal.aborted) setError(problem(err, "Could not read the local build."));
      } finally {
        if (!controller.signal.aborted) timer = setTimeout(() => void refresh(), 5000);
      }
    }
    void refresh();
    return () => { controller.abort(); clearTimeout(timer); };
  }, [run, pending, revision]);

  async function change(method: "PUT" | "DELETE") {
    setPending(method);
    try {
      const next = await runRequest<Preview>(runPath(run, "environment"), { method });
      setPreview(next);
      toast.show("ok", method === "PUT" ? `Local build of ${title} is starting.` : `Local build of ${title} stopped; its isolated data was removed.`);
    } catch (err) {
      const { message, detail } = problem(err, "The local build request failed.");
      toast.show("bad", message, { detail });
      // The profile may have changed since it was read: the banner then says what to set up.
      profile.refresh();
    } finally {
      setPending(undefined);
      setConfirmStop(false);
    }
  }

  const local = isLocalOrigin(window.location.hostname);
  const active = preview && ["running", "starting", "stopping"].includes(preview.state);
  const state = preview ? environmentWords[preview.state] ?? { word: humanize(preview.state), tone: "idle" as const } : undefined;
  return <Panel title="Local build" actions={preview && (active
    ? <Button size="sm" disabled={Boolean(pending) || preview.state === "stopping"} loading={pending === "DELETE"} onClick={() => setConfirmStop(true)}>Stop local build…</Button>
    : unavailable || refused || asking ? undefined
      : <Button size="sm" disabled={Boolean(pending)} loading={pending === "PUT"} onClick={() => void change("PUT")}>Start local build</Button>)}>
    <Stack>
      {error && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => { setError(undefined); setRevision(n => n + 1); }}>Retry</Button>}>{error.message}</Banner>}
      {((!preview && !error) || (asking && !active)) && <Loader label="Reading the local build" />}
      {refused && !active && <Banner tone="idle" title="No local build">This run&apos;s local build cannot start: {refused}.</Banner>}
      {unavailable && !refused && !active && <Banner tone="idle" title="Not set up"
        action={<Button size="sm" href="#/settings/project">Open project profile</Button>}>{unavailableWords[unavailable]}</Banner>}
      {preview && state && <>
        <Row>
          <Pill tone={state.tone}>{state.word}</Pill>
          {local && preview.state === "running" && preview.url && <Button size="sm" href={preview.url} external>Open local build</Button>}
        </Row>
        {!local && preview.state === "running" && preview.url && <KeyValue items={[{ label: "URL on the host", value: preview.url, data: true }]} />}
        {preview.message && (preview.state === "failed" ? <Banner tone="bad">{preview.message}</Banner> : <Text variant="muted">{preview.message}</Text>)}
        <LogView label="Recent local build output" lines={preview.log ? preview.log.trimEnd().split("\n") : []} maxLines={10} empty="No output yet." />
      </>}
    </Stack>
    {confirmStop && <ConfirmDialog open tone="danger" title="Stop local build?" confirmLabel="Stop local build" loading={pending === "DELETE"}
      onCancel={() => { if (!pending) setConfirmStop(false); }} onConfirm={() => void change("DELETE")}>
      Stop the local build of {title}? The preview stops and its isolated data is removed. The run and its worktree are not affected.
    </ConfirmDialog>}
  </Panel>;
}
