import type { ReactNode } from "react";
import { formatNumber } from "./internal";
import { Pill } from "./Pill";
import styles from "./RunCard.module.css";
import { SegmentBar } from "./SegmentBar";
import type { StateTone } from "./types";

export interface RunCardProps {
  /** What the run builds: the spec's title. */
  title: string;
  /** "run 0413". */
  runId: string;
  /** "Imperator + 3 hands". */
  crew?: string;
  tokens?: number;
  tone: StateTone;
  /** The state in words: "awaiting approval". */
  status: string;
  /** One tone per unit, in order. */
  segments?: readonly StateTone[];
  /** Buttons for this run, such as "Open". */
  actions?: ReactNode;
}

/** One run in a list. Built from Pill and SegmentBar; screens do not rebuild it from parts. */
export function RunCard({ title, runId, crew, tokens, tone, status, segments, actions }: RunCardProps) {
  const meta = [runId, crew, tokens !== undefined ? `${formatNumber(tokens)} tok` : undefined].filter(Boolean);
  return (
    <article className={styles.card} aria-label={`${title}, ${status}`}>
      <div>
        <h3 className={styles.title}>{title}</h3>
        <p className={styles.meta}>{meta.join(" · ")}</p>
      </div>
      <Pill tone={tone}>{status}</Pill>
      {segments && segments.length > 0 ? (
        <div className={styles.full}>
          <SegmentBar segments={segments} />
        </div>
      ) : null}
      {actions ? <div className={styles.actions}>{actions}</div> : null}
    </article>
  );
}
