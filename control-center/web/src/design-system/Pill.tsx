import styles from "./Pill.module.css";
import type { StateTone } from "./types";

export interface PillProps {
  /** ok: harvested, passed, merged · wait: running, awaiting approval · bad: failed, over budget · idle: queued, disabled, report-only. */
  tone: StateTone;
  /** The state in words. A pill is never colour alone. */
  children: string;
}

/** The state of a run, unit, gate, review, order or device. */
export function Pill({ tone, children }: PillProps) {
  return (
    <span className={styles.pill} data-tone={tone} title={children}>
      <span className={styles.dot} aria-hidden="true" />
      {children}
    </span>
  );
}
