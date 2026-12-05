import type { ReactNode } from "react";
import styles from "./OrderCard.module.css";
import { Pill } from "./Pill";
import { Switch } from "./Switch";

export interface OrderCardProps {
  /** "acme/storefront". */
  repo: string;
  forge: "GitHub" | "GitLab";
  /** Code Review or draft-to-ready AI Manual QA. */
  kind?: "review" | "qa";
  /** `post` writes findings to the forge; `report` only records them. */
  mode?: "post" | "report";
  /** Short strings: "target: main", "skip drafts", "paths: src/**". */
  filters: readonly string[];
  enabled: boolean;
  onEnabledChange?: (enabled: boolean) => void;
  /** Edit, remove. */
  actions?: ReactNode;
  disabled?: boolean;
}

/** A configured automation: repository, trigger or filters, and whether it is on. */
export function OrderCard({ repo, forge, kind = "review", mode = "report", filters, enabled, onEnabledChange, actions, disabled }: OrderCardProps) {
  return (
    <article className={styles.card} aria-label={kind === "qa" ? `AI Manual QA order for ${repo}` : `Review order for ${repo}`}>
      <div className={styles.head}>
        <div className={styles.who}>
          <h3 className={styles.repo}>{repo}</h3>
          <span className={styles.forge}>
            {forge}
            {kind === "qa" ? <Pill tone="idle">draft → ready</Pill> : mode === "report" ? <Pill tone="idle">report-only</Pill> : <span>posts comments</span>}
          </span>
        </div>
        <Switch label={kind === "qa" ? "QA" : "Review"} accessibleLabel={kind === "qa" ? `AI Manual QA ${repo}` : `Review ${repo}`} checked={enabled} onChange={onEnabledChange} disabled={disabled} />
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
        <p className={styles.none}>{kind === "qa" ? "Starts only after an observed draft becomes ready for review." : `No filters: every new ${forge === "GitHub" ? "pull request" : "merge request"} is reviewed.`}</p>
      )}
      {actions ? <div className={styles.actions}>{actions}</div> : null}
    </article>
  );
}
