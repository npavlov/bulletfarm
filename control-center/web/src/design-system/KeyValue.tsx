import { Fragment, type ReactNode } from "react";
import styles from "./KeyValue.module.css";

export interface KeyValueItem {
  label: string;
  value: ReactNode;
  /** Ids, counts, durations: set the value in the data face. */
  data?: boolean;
}

export interface KeyValueProps {
  items: readonly KeyValueItem[];
}

/** Label and value pairs: the details of a run. Stacks on a phone. */
export function KeyValue({ items }: KeyValueProps) {
  return (
    <dl className={styles.list}>
      {items.map((item) => (
        <Fragment key={item.label}>
          <dt className={styles.key}>{item.label}</dt>
          <dd className={styles.value} data-face={item.data ? "data" : undefined}>
            {item.value}
          </dd>
        </Fragment>
      ))}
    </dl>
  );
}
