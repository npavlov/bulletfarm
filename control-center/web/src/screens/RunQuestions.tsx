import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, Checkbox, Dialog, KeyValue, Loader, Panel, Pill, Row, Stack, TextField } from "../design-system";

type Questions = components["schemas"]["RunQuestions"];

async function call(run: string, init?: RequestInit): Promise<Questions> {
  const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}/${init ? "answers" : "questions"}`, init);
  const data = await response.json();
  if (!response.ok) throw new Error(data.message || `Request failed (HTTP ${response.status}).`);
  return data;
}

const stateLabel = { none: "No questions", waiting: "Waiting for answers", answered: "Answered" } as const;

/** Clarifying questions asked before the design (full flow) or the code (direct flow). */
/** changed: re-read when the run's recorded state moves (e.g. it starts waiting for answers). */
export function RunQuestions({ run, changed, onAnswered }: { run: string; changed?: string; onAnswered?(): void }) {
  const [data, setData] = useState<Questions>();
  const [error, setError] = useState("");
  const [open, setOpen] = useState(false);
  const [answers, setAnswers] = useState<Record<string, string>>({});
  const [fillDefaults, setFillDefaults] = useState(false);
  const [busy, setBusy] = useState(false);
  const [dialogError, setDialogError] = useState("");
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    call(run, undefined).then(result => { if (!controller.signal.aborted) { setData(result); setError(""); } })
      .catch((e: Error) => { if (!controller.signal.aborted && e.name !== "AbortError") setError(e.message); });
    return () => controller.abort();
  }, [run, revision, changed]);

  async function submit(defaults: boolean) {
    setBusy(true);
    setDialogError("");
    try {
      const result = await call(run, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ answers: defaults && !fillDefaults ? {} : answers, defaults: defaults || fillDefaults }),
      });
      setData(result);
      setOpen(false);
      setAnswers({});
      onAnswered?.();
    } catch (e) {
      setDialogError((e as Error).message);
    } finally {
      setBusy(false);
    }
  }

  if (error) return <Banner tone="bad" action={<Button size="sm" onClick={() => setRevision(v => v + 1)}>Retry</Button>}>{error}</Banner>;
  if (!data) return <Loader label="Reading clarifying questions" />;
  // Runs from before clarifying questions, or an unexpected reply: nothing to show.
  if (!Array.isArray(data.questions) || (data.state === "none" && data.questions.length === 0)) return null;

  const waiting = data.state === "waiting";
  const asker = data.role === "solo" ? "Solo" : "Architect";
  const missing = data.questions.filter(q => !(answers[q.id] ?? "").trim());
  return <Panel title="Clarifying questions"
    actions={waiting ? <Button size="sm" tone="primary" onClick={() => { setDialogError(""); setOpen(true); }}>Answer questions</Button> : undefined}>
    <Stack>
      <Row><Pill tone={waiting ? "wait" : "ok"}>{stateLabel[data.state]}</Pill></Row>
      {waiting && <Banner tone="wait">
        The {asker} asked {data.questions.length === 1 ? "one question" : `${data.questions.length} questions`} whose answers change the
        {data.flow === "direct" ? " code" : " design"}. The run continues when you answer or accept the proposed defaults.
      </Banner>}
      {data.summary && <KeyValue items={[{ label: "What was checked", value: data.summary }]} />}
      {data.questions.map(q => <KeyValue key={q.id} items={[
        { label: q.id.toUpperCase(), value: q.question },
        { label: "Why it matters", value: q.why },
        { label: "Proposed default", value: q.default },
        { label: "Answer", value: q.answer ? (q.answer_source === "default" ? `${q.answer} (accepted default)` : q.answer) : "Waiting for the operator" },
      ]} />)}
      {data.answered_at && <KeyValue items={[{ label: "Answered", value: `${data.answered_at}${data.answered_by ? " by " + data.answered_by : ""}` },
        { label: "Recorded in", value: data.path, data: true }]} />}
    </Stack>
    {open && <Dialog open title="Answer questions" dismissible={!busy} onClose={() => setOpen(false)} actions={<>
      <Button disabled={busy} onClick={() => void submit(true)}>Accept all defaults</Button>
      <Button tone="primary" loading={busy} disabled={missing.length > 0 && !fillDefaults}
        onClick={() => void submit(false)}>Submit answers</Button>
    </>}>
      <Stack>
        {dialogError && <Banner tone="bad">{dialogError}</Banner>}
        {data.questions.map(q => <TextField key={q.id} type="multiline" rows={3} label={`${q.id.toUpperCase()}. ${q.question}`}
          hint={`Why: ${q.why} Default: ${q.default}`} placeholder={q.default} value={answers[q.id] ?? ""} disabled={busy}
          onChange={value => setAnswers(current => ({ ...current, [q.id]: value }))} />)}
        <Checkbox label="Use the proposed default for questions I leave empty" checked={fillDefaults} onChange={setFillDefaults} disabled={busy} />
        <Banner tone="idle">Answers are binding on the next step and are committed with the {data.flow === "direct" ? "code" : "design"} in questions.md.</Banner>
      </Stack>
    </Dialog>}
  </Panel>;
}
