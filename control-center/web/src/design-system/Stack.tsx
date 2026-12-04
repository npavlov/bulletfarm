import type { ReactNode } from "react";
import styles from "./Layout.module.css";
import type { SpaceStep } from "./types";

export interface StackProps {
  /** Space between children: a step of --bf-space-*. Default 3 (12 px). */
  gap?: SpaceStep;
  children: ReactNode;
}

/** Children one under another. */
export function Stack({ gap = 3, children }: StackProps) {
  return (
    <div className={styles.stack} data-gap={gap}>
      {children}
    </div>
  );
}
