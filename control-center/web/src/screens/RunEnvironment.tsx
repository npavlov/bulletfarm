import { useEffect, useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import { isLocalOrigin } from "../api/localOrigin";
import { Banner, Button, ConfirmDialog, KeyValue, Loader, LogView, Panel, Pill, Row, Stack, Text, useToast } from "../design-system";
import { runPath, runRequest } from "./runApi";
import { environmentWords, humanize } from "./runWords";

type Preview = components["schemas"]["RunEnvironment"];

/** The feature's local build in an isolated environment: the Local build tab. */
export function RunEnvironment({ run, title = run }: { run: string; title?: string }) {
  const toast = useToast();
  const [preview, setPreview] = useState<Preview>();
  const [error, setError] = useState<Problem>();
  const [pending, setPending] = useState<"PUT" | "DELETE">();
  const [confirmStop, setConfirmStop] = useState(false);
  const [revision, setRevision] = useState(0);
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
    : <Button size="sm" disabled={Boolean(pending)} loading={pending === "PUT"} onClick={() => void change("PUT")}>Start local build</Button>)}>
    <Stack>
      {error && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => { setError(undefined); setRevision(n => n + 1); }}>Retry</Button>}>{error.message}</Banner>}
      {!preview && !error && <Loader label="Reading the local build" />}
      {preview && state && <>
        <Row>
          <Pill tone={state.tone}>{state.word}</Pill>
          {local && preview.state === "running" && preview.url && <Button size="sm" href={preview.url} external>Open local build</Button>}
        </Row>
        {!local && preview.url && <KeyValue items={[{ label: "URL on the host", value: preview.url, data: true }]} />}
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
