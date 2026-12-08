import { absoluteTime, relativeTime } from "./internal";
import { Tooltip } from "./Tooltip";
import styles from "./Timestamp.module.css";

export interface TimestampProps {
  /** An ISO 8601 time, or a Date. */
  value: string | Date;
  /** The time the relative words are measured from. Default: now. For tests and specimens. */
  now?: Date;
}

/** A moment as relative words, with the absolute time in a Tooltip and in the <time> element. */
export function Timestamp({ value, now }: TimestampProps) {
  const at = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(at.getTime())) return <span className={styles.time}>{String(value)}</span>;
  const absolute = absoluteTime(at);
  return (
    <Tooltip content={absolute}>
      {/* Focusable so keyboard users can read the absolute time in the tooltip. */}
      {/* eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex */}
      <time className={styles.time} dateTime={at.toISOString()} tabIndex={0}>
        {relativeTime(at, now)}
      </time>
    </Tooltip>
  );
}
