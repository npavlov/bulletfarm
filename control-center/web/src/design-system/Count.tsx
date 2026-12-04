import styles from "./Count.module.css";
import { formatNumber } from "./internal";
import { VisuallyHidden } from "./VisuallyHidden";

export interface CountProps {
  value: number;
  /** Above this, shows "max+". */
  max?: number;
  /** What is counted, read out after the number: "runs". */
  label?: string;
}

/** A small number on a tab or a row. */
export function Count({ value, max = 999, label }: CountProps) {
  const shown = value > max ? `${formatNumber(max)}+` : formatNumber(value);
  return (
    <span className={styles.count}>
      {shown}
      {label ? <VisuallyHidden> {label}</VisuallyHidden> : null}
    </span>
  );
}
