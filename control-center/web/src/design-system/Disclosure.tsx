import type { ReactNode } from "react";
import styles from "./Disclosure.module.css";
import { PixelIcon } from "./PixelIcon";

export interface DisclosureProps {
  /** What is inside, in a few words: "Not needed (3)", "Raw plan JSON". Always visible. */
  summary: ReactNode;
  /** Shown when open. */
  children: ReactNode;
  /** Starts open. Default closed. */
  defaultOpen?: boolean;
}

/**
 * Secondary detail behind a summary line the person opens: a native
 * details element, so it works by keyboard and is announced as expanded or
 * collapsed without script. Never hide what a decision depends on in one.
 */
export function Disclosure({ summary, children, defaultOpen = false }: DisclosureProps) {
  return (
    <details className={styles.disclosure} open={defaultOpen || undefined}>
      <summary className={styles.summary}>
        <span className={styles.chevron} aria-hidden="true">
          <PixelIcon name="chevron-down" size="sm" color="inherit" />
        </span>
        <span className={styles.label}>{summary}</span>
      </summary>
      <div className={styles.body}>{children}</div>
    </details>
  );
}
