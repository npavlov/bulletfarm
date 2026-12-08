import type { ReactNode } from "react";
import { formatNumber } from "./internal";
import { KeyValue } from "./KeyValue";
import { Pill } from "./Pill";
import styles from "./RunCard.module.css";
import { SegmentBar } from "./SegmentBar";
import type { StateTone } from "./types";

export interface RunCardProps {
  /** What the run builds: the spec's title. */
  title: string;
  /** "run 0413". */
  runId: string;
  /** "Architect + 3 hands". */
  crew?: string;
  /** Feature, AI Manual QA, Code Review, or Legacy run. */
  kind?: string;
  /** Spec, source feature, or reviewed change. */
  source?: string;
  /** Closed and total live units; rendered as words and a SegmentBar. */
  progress?: { closed: number; total: number };
  tokens?: number;
  tone: StateTone;
  /** The state in words: "awaiting approval". */
  status: string;
  /** One tone per unit, in order. */
  segments?: readonly StateTone[];
  /** What is happening now, who or what is waited for, and how the run advances. */
  nextAction?: { currentStep: string; waitingFor: string; advanceBy: string };
  /** Buttons for this run, such as "Open". */
  actions?: ReactNode;
}

/** One run in a list. Built from Pill and SegmentBar; screens do not rebuild it from parts. */
export function RunCard({ title, runId, crew, kind, source, progress, tokens, tone, status, segments, nextAction, actions }: RunCardProps) {
  const meta = [kind, runId, crew, progress ? `${progress.closed}/${progress.total} units` : undefined, tokens !== undefined ? `${formatNumber(tokens)} tok` : undefined].filter(Boolean);
  const progressSegments = segments ?? (progress ? [
    ...Array<StateTone>(progress.closed).fill("ok"),
    ...Array<StateTone>(Math.max(0, progress.total - progress.closed)).fill("idle"),
  ] : undefined);
  // A next action with empty fields says nothing: leave those rows out rather than show blanks.
  const nextItems = nextAction ? [
    { label: "Current step", value: nextAction.currentStep.trim() },
    { label: "Waiting for", value: nextAction.waitingFor.trim() },
    { label: "Can advance", value: nextAction.advanceBy.trim() },
  ].filter((item) => item.value) : [];
  return (
    <article className={styles.card} aria-label={`${title}, ${status}`}>
      <div>
        <h3 className={styles.title}>{title}</h3>
        <p className={styles.meta}>{meta.join(" · ")}</p>
        {source ? <p className={styles.source}>{source}</p> : null}
      </div>
      <Pill tone={tone}>{status}</Pill>
      {progressSegments && progressSegments.length > 0 ? (
        <div className={styles.full}>
          <SegmentBar segments={progressSegments} label={progress && !segments ? "Run progress" : "Units"} />
        </div>
      ) : null}
      {nextItems.length > 0 ? <div className={styles.full}><KeyValue items={nextItems} /></div> : null}
      {actions ? <div className={styles.actions}>{actions}</div> : null}
    </article>
  );
}
