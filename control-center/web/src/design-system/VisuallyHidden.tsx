import type { ReactNode } from "react";
import styles from "./VisuallyHidden.module.css";

/** Text for assistive technology only. Used inside components. `div` when it holds block content such as a table. */
export function VisuallyHidden({ children, id, as = "span" }: { children: ReactNode; id?: string; as?: "span" | "div" }) {
  const Element = as;
  return (
    <Element className={styles.hidden} id={id}>
      {children}
    </Element>
  );
}
