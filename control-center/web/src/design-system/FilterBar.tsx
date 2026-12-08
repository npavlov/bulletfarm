import type { ReactNode } from "react";
import { Button } from "./Button";
import styles from "./FilterBar.module.css";
import { TextField } from "./TextField";

export interface FilterBarProps {
  /** The search box: title, id, source. */
  search?: { value: string; onChange: (value: string) => void; placeholder?: string; label?: string };
  /** Filter controls: Select, SegmentedControl, Checkbox. */
  children?: ReactNode;
  /** The result, in words: "12 of 37 runs". Announced politely when it changes. */
  summary?: string;
  /** Shown as "Clear filters" when given: pass it only while a filter is set. */
  onClear?: () => void;
}

/** Narrows the table under it: search, filter controls, the result count and Clear filters. Wraps on narrow screens. */
export function FilterBar({ search, children, summary, onClear }: FilterBarProps) {
  return (
    <div className={styles.bar} role="search">
      <div className={styles.controls}>
        {search ? (
          <div className={styles.search}>
            <TextField
              type="search"
              label={search.label ?? "Search"}
              placeholder={search.placeholder}
              value={search.value}
              onChange={(value) => search.onChange(value)}
            />
          </div>
        ) : null}
        {children}
      </div>
      <div className={styles.result}>
        {summary !== undefined ? (
          <span className={styles.summary} role="status">
            {summary}
          </span>
        ) : null}
        {onClear ? (
          <Button size="sm" tone="ghost" onClick={onClear}>
            Clear filters
          </Button>
        ) : null}
      </div>
    </div>
  );
}
