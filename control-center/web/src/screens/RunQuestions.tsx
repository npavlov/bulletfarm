import { useState } from "react";
import { problem, type Problem } from "../api/client";
import type { components } from "../api/schema";
import {
  Banner, Button, Checkbox, Dialog, KeyValue, Loader, Panel, Pill, Row, Stack, Text, TextField, Timestamp, useToast,
} from "../design-system";
import { postJson, runPath, runRequest } from "./runApi";
import { askerWord, useRunQuestions } from "./runQuestionsData";

type Questions = components["schemas"]["RunQuestions"];

function questionLabel(id: string, index: number): string {
  const number = /^q(\d)$/i.exec(id)?.[1];
  return `Question ${number ?? index + 1}`;
}


const stateWords = {
  none: { word: "No questions", tone: "idle" },
  waiting: { word: "Waiting for answers", tone: "wait" },
  answered: { word: "Answered", tone: "ok" },
} as const;

export interface AnswerQuestionsDialogProps {
  run: string;
  /** The questions when already read; otherwise the dialog reads them when it opens. */
  questions?: Questions;
  onClose(): void;
  onAnswered?(result: Questions): void;
}

/**
 * Answers the run's clarifying questions. Submitting is the confirmation: it advances the run.
 * Opened from the runs list, the run's header, its Next strip and its Questions tab.
 */
export function AnswerQuestionsDialog({ run, questions, onClose, onAnswered }: AnswerQuestionsDialogProps) {
  const own = useRunQuestions(questions ? "" : run);
  const data = questions ?? own.data;
  const toast = useToast();
  const [answers, setAnswers] = useState<Record<string, string>>({});
  const [fillDefaults, setFillDefaults] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();

  async function submit(defaults: boolean) {
    setBusy(true);
    setError(undefined);
    try {
      const result = await runRequest<Questions>(runPath(run, "answers"), postJson({
        answers: defaults && !fillDefaults ? {} : answers, defaults: defaults || fillDefaults,
      }));
      toast.show("ok", `Answers sent. The ${askerWord(data)} continues.`);
      onAnswered?.(result);
      onClose();
    } catch (e) {
      setError(problem(e, "Could not record the answers."));
    } finally {
      setBusy(false);
    }
  }

  const list = data && Array.isArray(data.questions) ? data.questions : [];
  const missing = list.filter(q => !(answers[q.id] ?? "").trim());
  const waiting = data?.state === "waiting";
  return <Dialog open size="lg" title="Answer questions" dismissible={!busy} onClose={onClose} actions={<>
    <Button disabled={busy} onClick={onClose}>Cancel</Button>
    <Button disabled={busy || !waiting} onClick={() => void submit(true)}>Accept all defaults</Button>
    <Button tone="primary" loading={busy} disabled={!waiting || (missing.length > 0 && !fillDefaults)}
      onClick={() => void submit(false)}>Submit answers</Button>
  </>}>
    <Stack>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      {own.error && !data && <Banner tone="bad">{own.error}</Banner>}
      {!data && !own.error && <Loader label="Reading clarifying questions" />}
      {data && !waiting && <Banner tone="idle">These questions are no longer waiting for answers.</Banner>}
      {data && waiting && <Text>
        The {askerWord(data)} asked {list.length === 1 ? "one question" : `${list.length} questions`} whose answers change
        the {data.flow === "direct" ? "code" : "design"}. Each has a proposed default. The run continues when you submit.
      </Text>}
      {list.map((q, index) => <TextField key={q.id} type="multiline" rows={3} label={`${questionLabel(q.id, index)}. ${q.question}`}
        hint={`Why it matters: ${q.why} Default: ${q.default}`} placeholder={q.default} value={answers[q.id] ?? ""} disabled={busy || !waiting}
        onChange={value => setAnswers(current => ({ ...current, [q.id]: value }))} />)}
      {waiting && <Checkbox label="Use the proposed default for questions I leave empty" checked={fillDefaults} onChange={setFillDefaults} disabled={busy} />}
      {waiting && <Text variant="small">Answers are binding on the next step and are committed with the {data?.flow === "direct" ? "code" : "design"} in questions.md.</Text>}
    </Stack>
  </Dialog>;
}

/** Clarifying questions asked before the design (full flow) or the code (direct flow): the Questions tab. */
export function RunQuestions({ run, questions, changed, onAnswered }: {
  run: string;
  /** Already read by the run view; without it the panel reads them itself. */
  questions?: Questions;
  /** Re-read when the run's recorded state moves (e.g. it starts waiting for answers). */
  changed?: string;
  onAnswered?(result: Questions): void;
}) {
  const own = useRunQuestions(questions ? "" : run, changed);
  const [answered, setAnswered] = useState<Questions>();
  const data = questions ?? answered ?? own.data;
  const [open, setOpen] = useState(false);

  if (own.error && !data) return <Banner tone="bad" action={<Button size="sm" onClick={own.reload}>Retry</Button>}>{own.error}</Banner>;
  if (!data) return <Loader label="Reading clarifying questions" />;
  // Runs from before clarifying questions, or an unexpected reply: nothing to show.
  if (!Array.isArray(data.questions) || (data.state === "none" && data.questions.length === 0)) return null;

  const waiting = data.state === "waiting";
  const state = stateWords[data.state] ?? stateWords.none;
  return <Panel title="Questions"
    actions={waiting ? <Button size="sm" tone="primary" onClick={() => setOpen(true)}>Answer questions</Button> : undefined}>
    <Stack>
      <Row><Pill tone={state.tone}>{state.word}</Pill></Row>
      {waiting && <Text>
        The {askerWord(data)} asked {data.questions.length === 1 ? "one question" : `${data.questions.length} questions`} whose answers change the
        {data.flow === "direct" ? " code" : " design"}. The run continues when you answer or accept the proposed defaults.
      </Text>}
      {data.summary && <KeyValue items={[{ label: "What was checked", value: data.summary }]} />}
      {data.questions.map((q, index) => <KeyValue key={q.id} items={[
        { label: questionLabel(q.id, index), value: q.question },
        { label: "Why it matters", value: q.why },
        { label: "Proposed default", value: q.default },
        { label: "Answer", value: q.answer ? (q.answer_source === "default" ? `${q.answer} (accepted default)` : q.answer) : "Waiting for you" },
      ]} />)}
      {data.answered_at && <KeyValue items={[
        { label: "Answered at", value: <>{<Timestamp value={data.answered_at} />}{data.answered_by ? ` by ${data.answered_by}` : ""}</> },
        { label: "Recorded in", value: data.path, data: true }]} />}
    </Stack>
    {open && <AnswerQuestionsDialog run={run} questions={data} onClose={() => setOpen(false)}
      onAnswered={result => { setAnswered(result); onAnswered?.(result); }} />}
  </Panel>;
}
