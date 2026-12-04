import styles from "./Stat.module.css";

export interface StatProps {
  label: string;
  /** Already formatted: "1,204,880". */
  value: string | number;
  unit?: string;
  note?: string;
}

/** One figure that matters, with its label and unit. */
export function Stat({ label, value, unit, note }: StatProps) {
  return (
    <div className={styles.stat}>
      <span className={styles.label}>{label}</span>
      <span className={styles.value}>
        {value}
        {unit ? <span className={styles.unit}>{unit}</span> : null}
      </span>
      {note ? <span className={styles.note}>{note}</span> : null}
    </div>
  );
}
