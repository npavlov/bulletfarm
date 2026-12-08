import { useEffect, useRef, type KeyboardEvent, type ReactNode } from "react";
import { PixelIcon, type PixelIconName } from "./PixelIcon";
import { Count } from "./Count";
import { nextIndex, useControllable, useScrollHint } from "./internal";
import styles from "./Tabs.module.css";

export interface TabItem<T extends string = string> {
  id: T;
  label: string;
  icon?: PixelIconName;
  /** A small number beside the label. */
  count?: number;
  /** What the count counts, read out after it: "need you". */
  countLabel?: string;
}

export interface TabsProps<T extends string = string> {
  /** Names the set of tabs: "Sections", "Run 0413". */
  label: string;
  items: readonly TabItem<T>[];
  value?: T;
  defaultValue?: T;
  /** `navigation` renders real route links; `primary` and `secondary` switch views. */
  variant?: "primary" | "secondary" | "navigation";
  /** Required for navigation: the route each item opens. */
  href?: (id: T) => string;
  onChange?: (id: T) => void;
  /**
   * Builds the id of the panel each tab shows, so tabs point at their panel
   * (aria-controls). Give the panel that id, role="tabpanel" and
   * aria-labelledby={tabId(id)}.
   */
  panelId?: (id: T) => string;
  /** Builds each tab's own id. Default: derived from panelId. */
  tabId?: (id: T) => string;
  /** `scroll` keeps many tabs on one line, scrolling sideways; the selected tab scrolls into view. Default `wrap`. */
  overflow?: "wrap" | "scroll";
}

export interface TabPanelProps {
  /** The panel's id: the value `panelId` gives its tab. */
  id: string;
  /** The id of the tab that shows it. Default: `${id}-tab`, as Tabs derives it. */
  tabId?: string;
  children: ReactNode;
}

/** The view a tab shows. Pairs with Tabs through `panelId`. */
export function TabPanel({ id, tabId, children }: TabPanelProps) {
  return (
    <div role="tabpanel" id={id} aria-labelledby={tabId ?? `${id}-tab`} className={styles.panel}>
      {children}
    </div>
  );
}

/** Moves between views. Arrow keys move between tabs; the focused tab is shown. */
export function Tabs<T extends string = string>({
  label,
  items,
  value,
  defaultValue,
  variant = "primary",
  href,
  onChange,
  panelId,
  tabId,
  overflow = "wrap",
}: TabsProps<T>) {
  const first = items[0]?.id;
  const [selected, setSelected] = useControllable<T | undefined>(value, defaultValue ?? first, (id) => {
    if (id !== undefined) onChange?.(id);
  });
  const refs = useRef<(HTMLButtonElement | null)[]>([]);
  const listRef = useScrollHint<HTMLDivElement>(overflow === "scroll");
  const selectedIndex = items.findIndex((item) => item.id === selected);

  useEffect(() => {
    if (overflow !== "scroll" || selectedIndex < 0) return;
    refs.current[selectedIndex]?.scrollIntoView?.({ block: "nearest", inline: "nearest" });
  }, [overflow, selectedIndex]);

  if (variant === "navigation") {
    return (
      <div ref={listRef} className={styles.list} data-variant={variant} data-overflow={overflow}>
        {items.map((item) => (
          <a key={item.id} href={href?.(item.id)} className={styles.tab} aria-current={item.id === selected ? "page" : undefined}
            onClick={onChange ? (event) => {
              if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
              event.preventDefault();
              onChange(item.id);
            } : undefined}>
            {item.icon && <PixelIcon name={item.icon} size="sm" color="inherit" />}
            {item.label}
            {item.count !== undefined ? <Count value={item.count} label={item.countLabel} /> : null}
          </a>
        ))}
      </div>
    );
  }

  function onKeyDown(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    const next = nextIndex(event.key, index, items.length);
    const item = next === null ? undefined : items[next];
    if (next === null || !item) return;
    event.preventDefault();
    setSelected(item.id);
    refs.current[next]?.focus();
  }

  return (
    <div ref={listRef} role="tablist" aria-label={label} className={styles.list} data-variant={variant} data-overflow={overflow}>
      {items.map((item, index) => {
        const isSelected = item.id === selected;
        return (
          <button
            key={item.id}
            ref={(el) => {
              refs.current[index] = el;
            }}
            type="button"
            role="tab"
            id={tabId?.(item.id) ?? (panelId ? `${panelId(item.id)}-tab` : undefined)}
            aria-selected={isSelected}
            aria-controls={panelId?.(item.id)}
            tabIndex={isSelected ? 0 : -1}
            className={styles.tab}
            onClick={() => setSelected(item.id)}
            onKeyDown={(event) => onKeyDown(event, index)}
          >
            {item.icon && <PixelIcon name={item.icon} size="sm" color="inherit" />}
            {item.label}
            {item.count !== undefined ? <Count value={item.count} label={item.countLabel} /> : null}
          </button>
        );
      })}
    </div>
  );
}
