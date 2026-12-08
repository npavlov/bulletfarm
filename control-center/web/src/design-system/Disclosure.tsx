import type { ReactNode } from "react";
import styles from "./Disclosure.module.css";

export interface DisclosureProps {
  /** What opens, in a few words: "Technical details", "Limits", "CLI equivalent". */
  summary: string;
  /** Shown when open. */
  children: ReactNode;
  /** Starts open. Default closed. */
  defaultOpen?: boolean;
}

/**
 * Content a person rarely needs, behind a summary line that opens it: technical
 * details under an error, a wizard's limits, the CLI command for an action.
 * Takes its colour from where it sits, so it reads inside a Banner or a Toast.
 */
export function Disclosure({ summary, children, defaultOpen = false }: DisclosureProps) {
  return (
    <details className={styles.disclosure} open={defaultOpen || undefined}>
      <summary className={styles.summary}>
        <span className={styles.marker} aria-hidden="true">
          ▸
        </span>
        {summary}
      </summary>
      <div className={styles.body}>{children}</div>
    </details>
  );
}
