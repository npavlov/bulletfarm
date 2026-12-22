import { Button } from "./Button";
import styles from "./Freshness.module.css";
import { absoluteTime, clockTime } from "./internal";

export type FreshnessState = "live" | "refreshing" | "stale" | "offline";

export interface FreshnessProps {
  /** live: the last read succeeded · refreshing: a read is running · stale: the last read failed, older data is shown · offline: nothing could be read. */
  state: FreshnessState;
  /** When the data shown was last read successfully. */
  at?: Date;
  /** Why the data is stale or offline, in a few words: "gc unreachable". */
  reason?: string;
  /** The page's one manual refresh. Left out, no button is shown. */
  onRefresh?: () => void;
}

const glyphs: Record<FreshnessState, string> = { live: "●", refreshing: "◌", stale: "◐", offline: "⊘" };

function words(state: FreshnessState, at?: Date, reason?: string): string {
  const why = reason ? ` (${reason})` : "";
  switch (state) {
    case "live":
      return at ? `Live · updated ${clockTime(at)}` : "Live";
    case "refreshing":
      return at ? `Refreshing · updated ${clockTime(at)}` : "Refreshing";
    case "stale":
      return (at ? `Stale since ${clockTime(at)}` : "Stale") + why;
    case "offline":
      return "Offline" + why;
  }
}

/** How fresh the page's data is, and its one "Refresh now" button. Sits in the PageHeader. */
export function Freshness({ state, at, reason, onRefresh }: FreshnessProps) {
  return (
    <span className={styles.freshness} data-state={state}>
      <span className={styles.glyph} aria-hidden="true">
        {glyphs[state]}
      </span>
      <span className={styles.words} title={at ? `Last read ${absoluteTime(at)}` : undefined}>
        {words(state, at, reason)}
      </span>
      {onRefresh ? (
        <Button size="sm" tone="ghost" onClick={onRefresh} loading={state === "refreshing"}>
          Refresh now
        </Button>
      ) : null}
    </span>
  );
}
