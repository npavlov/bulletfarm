import styles from "./SegmentBar.module.css";
import { toneWords, type StateTone } from "./types";

export interface SegmentBarProps {
  /** One tone per unit, in unit order. */
  segments: readonly StateTone[];
  /** What the segments are, read out before the summary. Default "Units". */
  label?: string;
}

const order: StateTone[] = ["ok", "wait", "bad", "idle"];

/** "Units: 2 done, 1 in motion, 2 not started". */
export function summarize(segments: readonly StateTone[], label = "Units"): string {
  const counts = order
    .map((tone) => [tone, segments.filter((s) => s === tone).length] as const)
    .filter(([, n]) => n > 0)
    .map(([tone, n]) => `${n} ${toneWords[tone]}`);
  return `${label}: ${counts.length ? counts.join(", ") : "none"}`;
}

/** A run's units as one segment each, with the same summary in visible words. */
export function SegmentBar({ segments, label = "Units" }: SegmentBarProps) {
  const summary = summarize(segments, label);
  return (
    <div className={styles.wrap}>
      <div className={styles.bar} role="img" aria-label={summary}>
        {segments.map((tone, i) => (
          <span key={i} className={styles.segment} data-tone={tone} />
        ))}
      </div>
      <span className={styles.summary} aria-hidden="true">{summary}</span>
    </div>
  );
}
