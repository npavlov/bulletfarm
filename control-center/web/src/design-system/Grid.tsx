import type { ReactNode } from "react";
import styles from "./Layout.module.css";
import type { SpaceStep } from "./types";

export interface GridProps {
  /** Default 4 (16 px). */
  gap?: SpaceStep;
  /** The narrowest a column gets before the grid drops a column: --bf-column-sm | md | lg. */
  min?: "sm" | "md" | "lg";
  children: ReactNode;
}

/** As many equal columns as fit; one column on a phone. */
export function Grid({ gap = 4, min = "md", children }: GridProps) {
  return (
    <div className={styles.grid} data-gap={gap} data-min={min}>
      {children}
    </div>
  );
}
