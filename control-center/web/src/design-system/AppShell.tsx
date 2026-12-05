import { useId, type ReactNode } from "react";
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
  children: ReactNode;
}

/** The frame of every screen: the bar with the mark, the name, the sections and the theme. */
export function AppShell<T extends string = string>({
  tabs,
  active,
  defaultActive,
  onNavigate,
  banner,
  layout = "bar",
  children,
}: AppShellProps<T>) {
  const mainId = useId();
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
