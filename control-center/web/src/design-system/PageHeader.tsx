import type { ReactNode } from "react";
import styles from "./PageHeader.module.css";

export interface PageHeaderProps {
  /** Twenty characters or fewer, in the display face. */
  title: string;
  /** The view's actions, on the right. One primary at most. */
  actions?: ReactNode;
}

/** The title of a view, with its actions. */
export function PageHeader({ title, actions }: PageHeaderProps) {
  return (
    <div className={styles.header}>
      <h1 className={styles.title}>{title}</h1>
      {actions ? <div className={styles.actions}>{actions}</div> : null}
    </div>
  );
}
