import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { isLocalOrigin } from "../api/localOrigin";
import { Banner, Button, KeyValue, Link, Loader, LogView, Panel, Pill, Row, Stack } from "../design-system";

type Preview = components["schemas"]["RunEnvironment"];
const tone = { stopped: "idle", starting: "wait", running: "ok", stopping: "wait", failed: "bad" } as const;

async function request(run: string, method: string, signal?: AbortSignal): Promise<Preview> {
  const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/environment`, { method, signal });
  const body = await response.json();
  if (!response.ok) throw new Error(body.message || `Preview request failed (HTTP ${response.status}).`);
  return body;
}

export function RunEnvironment({ run }: { run: string }) {
  const [preview, setPreview] = useState<Preview>();
  const [error, setError] = useState("");
  const [pending, setPending] = useState<"PUT" | "DELETE">();
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    if (pending) return;
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    async function refresh() {
      try {
        const data = await request(run, "GET", controller.signal);
        if (!controller.signal.aborted) setPreview(data);
      } catch (err) {
        if (!controller.signal.aborted) setError(err instanceof Error ? err.message : "Could not read the preview.");
      } finally {
        if (!controller.signal.aborted) timer = setTimeout(() => void refresh(), 5000);
      }
    }
    void refresh();
    return () => { controller.abort(); clearTimeout(timer); };
  }, [run, pending, revision]);

  async function change(method: "PUT" | "DELETE") {
    setPending(method);
    setError("");
    try { setPreview(await request(run, method)); }
    catch (err) { setError(err instanceof Error ? err.message : "The preview request failed."); }
    finally { setPending(undefined); }
  }

  const local = isLocalOrigin(window.location.hostname);
  const active = preview && ["running", "starting", "stopping"].includes(preview.state);
  return <Panel title="Local build"><Stack>
    {error && <Banner tone="bad" action={<Button size="sm" onClick={() => { setError(""); setRevision(n => n + 1); }}>Refresh</Button>}>{error}</Banner>}
    {!preview && !error && <Loader label="Reading preview status" />}
    {preview && <>
      <Row>
        <Pill tone={tone[preview.state]}>{preview.state}</Pill>
        {active
          ? <Button disabled={Boolean(pending) || preview.state === "stopping"} loading={pending === "DELETE"} onClick={() => void change("DELETE")}>Stop preview</Button>
          : <Button disabled={Boolean(pending)} loading={pending === "PUT"} onClick={() => void change("PUT")}>Start preview</Button>}
        {local && preview.state === "running" && preview.url && <Link href={preview.url} variant="standalone">Open local build</Link>}
      </Row>
      {!local && preview.url && <KeyValue items={[{ label: "URL on the host", value: preview.url, data: true }]} />}
      {preview.message && <Banner tone={preview.state === "failed" ? "bad" : "idle"}>{preview.message}</Banner>}
      <LogView label="Recent preview output" lines={preview.log ? preview.log.trimEnd().split("\n") : []} maxLines={10} empty="No preview output." />
    </>}
  </Stack></Panel>;
}
