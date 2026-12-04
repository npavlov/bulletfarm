import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Loader, Markdown, Panel, Pill, Row, Stack, TextField } from "../design-system";

type Design = components["schemas"]["DesignActionResult"];

async function request(run: string, verb: string, method: string, body?: object, signal?: AbortSignal, digest?: string): Promise<Design> {
  const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/${verb}`, {
    method, signal,
    headers: { ...(body && { "Content-Type": "application/json" }), ...(digest && { "X-Design-SHA256": digest }) },
    ...(body && { body: JSON.stringify(body) }),
  });
  const result = await response.json();
  if (!response.ok) throw new Error(result.message || `Request failed (HTTP ${response.status}).`);
  return result;
}

export function RunDesign({ run }: { run: string }) {
  const [design, setDesign] = useState<Design>();
  const [draft, setDraft] = useState<string>();
  const [note, setNote] = useState("");
  const [error, setError] = useState("");
  const [pending, setPending] = useState(false);
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout>;
    async function read() {
      try {
        const result = await request(run, "design", "GET", undefined, controller.signal);
        if (controller.signal.aborted) return;
        setDesign(result);
        setError("");
        if (result.phase === "planning" || result.phase === "replanning") timer = setTimeout(() => void read(), 5000);
      } catch (err) {
        if (!controller.signal.aborted) setError(err instanceof Error ? err.message : "Could not read the design.");
      }
    }
    void read();
    return () => { controller.abort(); clearTimeout(timer); };
  }, [run, revision]);

  async function change(verb: "design" | "approve" | "send-back") {
    setPending(true);
    setError("");
    try {
      const body = verb === "design" ? { content: draft, sha256: design?.sha256 } : verb === "send-back" ? { note } : undefined;
      const result = await request(run, verb, verb === "design" ? "PUT" : "POST", body, undefined, verb === "approve" ? design?.sha256 : undefined);
      setDesign(result);
      setDraft(undefined);
      setNote("");
      if (verb !== "design") setRevision(v => v + 1);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not update the design.");
    } finally { setPending(false); }
  }

  if (design?.phase === "unavailable") return null;
  const waiting = design?.phase === "awaiting_approval";
  return <Panel title="Technical design"><Stack>
    {error && <Banner tone="bad" action={<Button size="sm" onClick={() => { setDraft(undefined); setRevision(v => v + 1); }}>{draft === undefined ? "Reload design" : "Discard edits and reload"}</Button>}>{error}</Banner>}
    {!design && !error && <Loader label="Reading the design" />}
    {design && <>
      <Pill tone={waiting ? "wait" : "idle"}>{design.phase.replaceAll("_", " ")}</Pill>
      {draft !== undefined
        ? <TextField label="Design Markdown" type="multiline" data rows={14} value={draft} onChange={setDraft} disabled={pending} />
        : design.content && <Markdown source={design.content} label="Technical design document" />}
      {waiting && (draft !== undefined ? <Row>
        <Button tone="primary" loading={pending} onClick={() => void change("design")}>Save design</Button>
        <Button disabled={pending} onClick={() => setDraft(undefined)}>Cancel edits</Button>
      </Row> : <>
        <Row>
          <Button tone="primary" disabled={pending || !design.sha256} onClick={() => void change("approve")}>Approve design</Button>
          <Button disabled={pending} onClick={() => setDraft(design.content ?? "")}>Edit design</Button>
        </Row>
        <TextField label="Revision note" type="multiline" rows={2} value={note} onChange={setNote} disabled={pending} />
        <Row><Button disabled={pending || !note.trim()} onClick={() => void change("send-back")}>Send back to Architect</Button></Row>
      </>)}
    </>}
  </Stack></Panel>;
}
