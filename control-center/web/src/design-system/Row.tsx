import type { ReactNode } from "react";
import styles from "./Layout.module.css";
import type { SpaceStep } from "./types";

export interface RowProps {
  /** Default 3 (12 px). */
  gap?: SpaceStep;
  align?: "start" | "center" | "end" | "baseline" | "stretch";
  justify?: "start" | "center" | "between" | "end";
  /** Wraps onto more lines when there is no room. Default true, so a row works at 400 px. */
  wrap?: boolean;
  children: ReactNode;
}

/** Children side by side. */
export function Row({ gap = 3, align = "center", justify = "start", wrap = true, children }: RowProps) {
  return (
    <div className={styles.row} data-gap={gap} data-align={align} data-justify={justify} data-wrap={wrap}>
      {children}
    </div>
  );
}
