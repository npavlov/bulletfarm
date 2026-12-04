import type { ReactNode } from "react";
import styles from "./OrderCard.module.css";
import { Pill } from "./Pill";
import { Switch } from "./Switch";

export interface OrderCardProps {
  /** "acme/storefront". */
  repo: string;
  forge: "GitHub" | "GitLab";
  /** `post` writes findings to the forge; `report` only records them. */
  mode: "post" | "report";
  /** Short strings: "target: main", "skip drafts", "paths: src/**". */
  filters: readonly string[];
  enabled: boolean;
  onEnabledChange?: (enabled: boolean) => void;
  /** Edit, remove. */
  actions?: ReactNode;
  disabled?: boolean;
}

/** A review order: which repository Witness watches, with which filters, and whether it is on. */
export function OrderCard({ repo, forge, mode, filters, enabled, onEnabledChange, actions, disabled }: OrderCardProps) {
  return (
    <article className={styles.card} aria-label={`Review order for ${repo}`}>
      <div className={styles.head}>
        <div className={styles.who}>
          <h3 className={styles.repo}>{repo}</h3>
          <span className={styles.forge}>
            {forge}
            {mode === "report" ? <Pill tone="idle">report-only</Pill> : <span>posts comments</span>}
          </span>
        </div>
        <Switch label="Review" accessibleLabel={`Review ${repo}`} checked={enabled} onChange={onEnabledChange} disabled={disabled} />
      </div>
      {filters.length > 0 ? (
        <ul className={styles.chips} aria-label="Filters">
          {filters.map((f) => (
            <li key={f} className={styles.chip}>
              {f}
            </li>
          ))}
        </ul>
      ) : (
        <p className={styles.none}>No filters: every new merge request is reviewed.</p>
      )}
      {actions ? <div className={styles.actions}>{actions}</div> : null}
    </article>
  );
}
