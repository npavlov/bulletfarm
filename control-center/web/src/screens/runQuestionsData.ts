import { useCallback, useEffect, useState } from "react";
import type { components } from "../api/schema";
import { runPath, runRequest } from "./runApi";

export type Questions = components["schemas"]["RunQuestions"];

/** True when the run asked clarifying questions (now or earlier), or the operator corrected it: it gets a Questions tab. */
export function hasQuestions(data: Questions | undefined): boolean {
  return Boolean(data && Array.isArray(data.questions) &&
    (data.questions.length > 0 || data.state === "waiting" || (data.corrections ?? []).length > 0));
}

export function questionLabel(id: string, index: number): string {
  const number = /^q(\d)$/i.exec(id)?.[1];
  return `Question ${number ?? index + 1}`;
}

type Stage = components["schemas"]["RunStage"];

/**
 * The run's stages say it asked questions: its Questions stage waits for
 * answers, or finished with some asked. Used until the questions themselves
 * are read, so the run's tabs show at once instead of after that read.
 */
export function stagesAskedQuestions(stages: readonly Stage[] | undefined): boolean {
  const stage = stages?.find(item => item.id === "questions");
  return stage?.state === "waiting" || (stage?.state === "done" && /^[1-9][0-9]* asked/.test(stage.detail ?? ""));
}

export function askerWord(data: Questions | undefined): string {
  return data?.role === "solo" ? "Solo" : "Architect";
}

/** Reads a run's clarifying questions; re-reads when `changed` moves or `reload` is called. Off while `run` is empty. */
export function useRunQuestions(run: string, changed?: string) {
  const [data, setData] = useState<Questions>();
  const [error, setError] = useState("");
  const [settled, setSettled] = useState(false);
  const [revision, setRevision] = useState(0);
  useEffect(() => {
    if (!run) return;
    const controller = new AbortController();
    runRequest<Questions>(runPath(run, "questions"), { signal: controller.signal })
      .then(result => { if (!controller.signal.aborted) { setData(result); setError(""); setSettled(true); } })
      .catch((e: Error) => { if (!controller.signal.aborted && e.name !== "AbortError") { setError(e.message); setSettled(true); } });
    return () => controller.abort();
  }, [run, revision, changed]);
  const reload = useCallback(() => setRevision(v => v + 1), []);
  return { data, error, settled, reload, setData };
}

export type SpecFile = components["schemas"]["SpecFile"];

/** The files whose text the person changed, as answerRunQuestions and correctRun take them. */
export function changedSpecFiles(files: readonly SpecFile[] | undefined, edits: Readonly<Record<string, string>>) {
  return (files ?? []).flatMap(file => {
    const content = edits[file.path];
    return content === undefined || content === file.content ? [] : [{ path: file.path, content }];
  });
}
