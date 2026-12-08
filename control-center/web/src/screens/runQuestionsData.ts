import { useCallback, useEffect, useState } from "react";
import type { components } from "../api/schema";
import { runPath, runRequest } from "./runApi";

export type Questions = components["schemas"]["RunQuestions"];

/** True when the run asked clarifying questions (now or earlier): it gets a Questions tab. */
export function hasQuestions(data: Questions | undefined): boolean {
  return Boolean(data && Array.isArray(data.questions) && (data.questions.length > 0 || data.state === "waiting"));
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

