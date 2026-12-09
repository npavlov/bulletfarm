import { useEffect, useId, useRef, type ReactNode } from "react";
import styles from "./AppShell.module.css";
import { Link } from "./Link";
import { Logo } from "./Logo";
import { Tabs, type TabItem } from "./Tabs";
import { ThemeToggle } from "./ThemeToggle";

/** One fact about where the panel is working: the city it is attached to, the rig it serves. */
export interface AppShellContextItem {
  label: string;
  /** The name, set in the data face. */
  value: string;
  /** Opens where the fact is explained or changed, such as Settings › Rigs. */
  href?: string;
}

export interface AppShellProps<T extends string = string> {
  /** The app's sections: Runs, Code Review, Guzzoline, Orders. */
  tabs: readonly TabItem<T>[];
  active?: T;
  defaultActive?: T;
  onNavigate?: (id: T) => void;
  /** A standing condition, shown under the top bar. */
  banner?: ReactNode;
  /** Where the panel works ("City north", "Rig widgets"), under the name. Left out while unknown. */
  context?: readonly AppShellContextItem[];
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
  context,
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
        {context && context.length > 0 ? (
          <dl className={styles.context}>
            {context.map(item => (
              <div key={item.label} className={styles.fact}>
                <dt className={styles.factLabel}>{item.label}</dt>
                <dd className={styles.factValue}>{item.href ? <Link href={item.href}>{item.value}</Link> : item.value}</dd>
              </div>
            ))}
          </dl>
        ) : null}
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
