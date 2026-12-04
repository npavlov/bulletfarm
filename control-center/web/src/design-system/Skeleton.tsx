import styles from "./Skeleton.module.css";
import { VisuallyHidden } from "./VisuallyHidden";

export interface SkeletonProps {
  /** What is loading, in words: "Loading runs". Read out; the shapes are hidden from assistive technology. */
  label: string;
  /** `line`: lines of text. `card`: rows shaped like RunCard. `table`: a grid of rows and columns. */
  variant?: "line" | "card" | "table";
  /** Lines of text in the `line` variant; the last is shorter. Default 3. */
  lines?: number;
  /** Cards in the `card` variant, rows in the `table` variant. Default 3. */
  rows?: number;
  /** Columns in the `table` variant. Default 4. */
  columns?: number;
}

function count(n: number): number[] {
  return Array.from({ length: Math.max(1, Math.floor(n)) }, (_, i) => i);
}

/** The shape of a list that is loading, pulsing in steps. Still when reduced motion is asked for. */
export function Skeleton({ label, variant = "line", lines = 3, rows = 3, columns = 4 }: SkeletonProps) {
  return (
    <div className={styles.skeleton} role="status" aria-busy="true" data-variant={variant}>
      <VisuallyHidden>{label}</VisuallyHidden>
      <div className={styles.shapes} aria-hidden="true">
        {variant === "line"
          ? count(lines).map((i, _, all) => (
              <span key={i} className={styles.block} data-shape={i === all.length - 1 && all.length > 1 ? "last" : "line"} />
            ))
          : null}
        {variant === "card"
          ? count(rows).map((i) => (
              <div key={i} className={styles.card}>
                <div className={styles.cardText}>
                  <span className={styles.block} data-shape="title" />
                  <span className={styles.block} data-shape="meta" />
                </div>
                <span className={styles.block} data-shape="pill" />
                <span className={styles.block} data-shape="bar" />
              </div>
            ))
          : null}
        {variant === "table"
          ? count(rows).map((r) => (
              <div key={r} className={styles.row}>
                {count(columns).map((c) => (
                  <span key={c} className={styles.block} data-shape="cell" />
                ))}
              </div>
            ))
          : null}
      </div>
    </div>
  );
}
