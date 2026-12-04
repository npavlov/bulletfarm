import type { ReactNode } from "react";
import styles from "./EmptyState.module.css";
import { PixelIcon, type PixelIconName } from "./PixelIcon";

export interface EmptyStateProps {
  /** Twenty characters or fewer: "NO REVIEW ORDERS". */
  title: string;
  /** One or two sentences: what will appear here, and how to start. */
  children: ReactNode;
  /** The first action, usually one primary Button. */
  action?: ReactNode;
  icon?: PixelIconName;
  /** The heading level, so it fits the page outline. Default 2. */
  headingLevel?: 2 | 3;
}

/** What a view shows before it has anything. */
export function EmptyState({ title, children, action, icon, headingLevel = 2 }: EmptyStateProps) {
  const Heading = headingLevel === 3 ? "h3" : "h2";
  return (
    <div className={styles.empty}>
      {icon ? <PixelIcon name={icon} size="lg" /> : null}
      <Heading className={styles.title}>{title}</Heading>
      <p className={styles.text}>{children}</p>
      {action ?? null}
    </div>
  );
}
