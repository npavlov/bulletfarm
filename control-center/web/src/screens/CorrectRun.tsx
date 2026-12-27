import { useState } from "react";
import { problem, type Problem } from "../api/client";
import { Banner, Button, Dialog, Stack, Text, TextField, useToast } from "../design-system";
import { postJson, runPath, runRequest } from "./runApi";
import { changedSpecFiles, questionLabel, type Questions } from "./runQuestionsData";
import { SpecFields } from "./SpecFields";

/** What a correction does now, by where the run is. */
function consequence(data: Questions): string {
  if (data.flow === "direct") return "The run stopped, so nothing starts now. Resume the run afterwards: Solo then works from the correction.";
  switch (data.phase) {
    case "awaiting_approval":
      return "The design goes back to the Architect at once. Its new revision is reviewed again before it returns to you; both spend tokens.";
    case "reviewing":
      return "The design review in progress finishes. Its findings and your correction go to the Architect together, for one new revision and one more review; both spend tokens.";
    default:
      return "The design is not accepted until it follows the correction, and it is reviewed only after that.";
  }
}

/**
 * Corrects an answer, adds a fact or changes the spec before the design is
 * accepted. Submitting is the confirmation: the dialog says what follows.
 */
export function CorrectRunDialog({ run, questions, onClose, onCorrected }: {
  run: string;
  questions: Questions;
  onClose(): void;
  onCorrected(result: Questions): void;
}) {
  const toast = useToast();
  const [answers, setAnswers] = useState<Record<string, string>>({});
  const [note, setNote] = useState("");
  const [spec, setSpec] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();

  const answered = questions.questions.filter(q => q.answer);
  const corrected = Object.fromEntries(answered.flatMap(q => {
    const text = (answers[q.id] ?? "").trim();
    return text && text !== q.answer?.trim() ? [[q.id, text]] : [];
  }));
  const files = changedSpecFiles(questions.spec_files, spec);
  const nothing = Object.keys(corrected).length === 0 && !note.trim() && files.length === 0;

  async function submit() {
    setBusy(true);
    setError(undefined);
    try {
      const result = await runRequest<Questions>(runPath(run, "corrections"), postJson({
        ...(Object.keys(corrected).length > 0 ? { answers: corrected } : {}),
        ...(note.trim() ? { note: note.trim() } : {}),
        ...(files.length > 0 ? { spec_files: files } : {}),
      }));
      toast.show("ok", "Correction recorded in questions.md.");
      onCorrected(result);
      onClose();
    } catch (e) {
      setError(problem(e, "Could not record the correction."));
    } finally {
      setBusy(false);
    }
  }

  return <Dialog open size="lg" title="Correct answers or spec" dismissible={!busy} onClose={onClose} actions={<>
    <Button disabled={busy} onClick={onClose}>Cancel</Button>
    <Button tone="primary" loading={busy} disabled={nothing} onClick={() => void submit()}>Record correction</Button>
  </>}>
    <Stack>
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      <Text>{consequence(questions)}</Text>
      {answered.map((q, index) => <TextField key={q.id} type="multiline" rows={3} label={`${questionLabel(q.id, index)}. ${q.question}`}
        hint="Change the text to correct the answer." value={answers[q.id] ?? q.answer ?? ""} disabled={busy}
        onChange={value => setAnswers(current => ({ ...current, [q.id]: value }))} />)}
      <TextField label="Something else to follow (optional)" type="multiline" rows={3} value={note} onChange={setNote} disabled={busy}
        hint="A fact or a decision that no question covers." />
      <SpecFields files={questions.spec_files} edits={spec} disabled={busy}
        onChange={(path, content) => setSpec(current => ({ ...current, [path]: content }))} />
      <Text variant="small">The correction is committed on the run branch, in questions.md next to the original answer.</Text>
    </Stack>
  </Dialog>;
}
