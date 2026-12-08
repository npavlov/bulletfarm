import type { ReactNode } from "react";
import styles from "./Text.module.css";

export type TextVariant = "body" | "muted" | "small";

export interface TextProps {
  /** `body`: running text · `muted`: secondary text · `small`: captions and meta lines. */
  variant?: TextVariant;
  /** `p` for a paragraph (default), `span` inside a line, `div` around inline components. */
  as?: "p" | "span" | "div";
  children: ReactNode;
}

/** Prose in the text face: a paragraph, a muted explanation, a meta line. Screens never write a raw <p>. */
export function Text({ variant = "body", as: Element = "p", children }: TextProps) {
  return (
    <Element className={styles.text} data-variant={variant}>
      {children}
    </Element>
  );
}
