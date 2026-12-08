import { useEffect, useId, useRef, type ReactNode } from "react";
import styles from "./AppShell.module.css";
import { Logo } from "./Logo";
import { Tabs, type TabItem } from "./Tabs";
import { ThemeToggle } from "./ThemeToggle";

export interface AppShellProps<T extends string = string> {
  /** The app's sections: Runs, Code Review, Guzzoline, Orders. */
  tabs: readonly TabItem<T>[];
  active?: T;
  defaultActive?: T;
  onNavigate?: (id: T) => void;
  /** A standing condition, shown under the top bar. */
  banner?: ReactNode;
  layout?: "bar" | "workspace";
  /**
   * The current view (the route's path). When it changes, focus moves to the
   * content, so the next Tab starts in the new view. It stays put while the
   * person is moving through a tab list with the arrow keys or works in a dialog.
   */
  focusKey?: string;
  children: ReactNode;
}

/** True while focus is on a tab (arrow keys move it along its list) or inside a dialog. */
function focusIsInWidget(): boolean {
  const active = document.activeElement;
  return active instanceof Element && active.closest('[role="tablist"], dialog[open], [role="dialog"]') !== null;
}

/** The frame of every screen: the bar with the mark, the name, the sections and the theme. */
export function AppShell<T extends string = string>({
  tabs,
  active,
  defaultActive,
  onNavigate,
  banner,
  layout = "bar",
  focusKey,
  children,
}: AppShellProps<T>) {
  const mainId = useId();
  const previousKey = useRef(focusKey);
  useEffect(() => {
    const changed = previousKey.current !== focusKey;
    previousKey.current = focusKey;
    if (changed && !focusIsInWidget()) document.getElementById(mainId)?.focus();
  }, [focusKey, mainId]);
  return (
    <div className={styles.shell} data-layout={layout}>
      <a className={styles.skip} href={`#${mainId}`} onClick={event => {
        event.preventDefault();
        document.getElementById(mainId)?.focus();
      }}>
        Skip to content
      </a>
      <header className={styles.bar}>
        <div className={styles.brand}>
          <Logo variant="mark" decorative />
          <span className={styles.name}>BULLET FARM</span>
        </div>
        <nav className={styles.nav} aria-label="Sections">
          <Tabs<T> label="Sections" items={tabs} value={active} defaultValue={defaultActive} variant="navigation" href={id => "#/" + id} onChange={onNavigate} />
        </nav>
        <ThemeToggle />
      </header>
      <main id={mainId} className={styles.main} tabIndex={-1}>
        {banner ?? null}
        {children}
      </main>
    </div>
  );
}
