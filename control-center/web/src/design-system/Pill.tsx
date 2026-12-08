import styles from "./Pill.module.css";
import type { StateTone } from "./types";
import { VisuallyHidden } from "./VisuallyHidden";

export interface PillProps {
  /** ok: harvested, passed, merged · wait: running, awaiting approval · bad: failed, over budget · idle: queued, disabled, report-only. */
  tone: StateTone;
  /** The state in words. A pill is never colour alone. */
  children: string;
  /**
   * `word` (default) shows the words. `letter` shows a one-letter mark, such
   * as A, M, D, R or B for a changed file, with the words as its accessible
   * name and its hover text.
   */
  form?: "word" | "letter";
  /** The mark in the letter form. Default: the first letter of the words, upper case. */
  letter?: string;
}

/** The state of a run, unit, gate, review, order or device. */
export function Pill({ tone, children, form = "word", letter }: PillProps) {
  if (form === "letter") {
    return (
      <span className={styles.pill} data-tone={tone} data-form="letter" title={children}>
        <span aria-hidden="true">{(letter ?? children.charAt(0)).toUpperCase()}</span>
        <VisuallyHidden>{children}</VisuallyHidden>
      </span>
    );
  }
  return (
    <span className={styles.pill} data-tone={tone} title={children}>
      <span className={styles.dot} aria-hidden="true" />
      {children}
    </span>
  );
}
