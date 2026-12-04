import { createContext, useContext, useId, type ReactNode } from "react";
import styles from "./Panel.module.css";

const InsidePanel = createContext(false);

export interface PanelProps {
  /** Twenty characters or fewer: it is set in the display face. */
  title?: string;
  /** Buttons for the whole panel, on the right of the title. */
  actions?: ReactNode;
  children: ReactNode;
}

/** The one container. No nested panels: inside a panel, use cards and tables. */
export function Panel({ title, actions, children }: PanelProps) {
  const titleId = useId();
  const nested = useContext(InsidePanel);
  if (nested && import.meta.env.DEV) {
    console.error("Panel inside a Panel: panels do not nest. Use cards or tables inside a panel.");
  }
  const head =
    title || actions ? (
      <header className={styles.head}>
        {title ? (
          <h2 id={titleId} className={styles.title}>
            {title}
          </h2>
        ) : (
          <span />
        )}
        {actions ? <div className={styles.actions}>{actions}</div> : null}
      </header>
    ) : null;
  return (
    <InsidePanel.Provider value={true}>
      <section className={styles.panel} aria-labelledby={title ? titleId : undefined}>
        {head}
        <div className={styles.body}>{children}</div>
      </section>
    </InsidePanel.Provider>
  );
}
