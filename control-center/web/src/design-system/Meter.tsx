import { formatNumber } from "./internal";
import styles from "./Meter.module.css";
import type { StateTone } from "./types";

export interface MeterProps {
  label: string;
  value: number;
  max: number;
  /** "tok". */
  unit?: string;
  /** Share of `max` from which the meter warns. Default 0.8. */
  warnAt?: number;
}

type MeterTone = Exclude<StateTone, "idle">;

const words: Record<MeterTone, string> = {
  ok: "within budget",
  wait: "close to limit",
  bad: "over budget",
};

/** The tone a reading gets: ok below `warnAt`, wait up to the limit, bad at or over it. */
export function meterTone(value: number, max: number, warnAt = 0.8): MeterTone {
  const ratio = max > 0 ? value / max : 1;
  if (ratio >= 1) return "bad";
  if (ratio >= warnAt) return "wait";
  return "ok";
}

/** A budget against its limit. Tone and words follow the value. */
export function Meter({ label, value, max, unit, warnAt = 0.8 }: MeterProps) {
  const tone = meterTone(value, max, warnAt);
  const percent = max > 0 ? Math.min(100, Math.max(0, (value / max) * 100)) : 100;
  const reading = `${formatNumber(value)} / ${formatNumber(max)}${unit ? ` ${unit}` : ""}`;
  return (
    <div className={styles.meter} data-tone={tone}>
      <div className={styles.top}>
        <span>{label}</span>
        <span className={styles.reading}>
          {reading} · <span className={styles.word}>{words[tone]}</span>
        </span>
      </div>
      <div
        className={styles.track}
        role="meter"
        aria-label={label}
        aria-valuemin={0}
        aria-valuemax={max}
        aria-valuenow={Math.min(value, max)}
        aria-valuetext={`${reading}, ${words[tone]}`}
      >
        <div className={styles.fill} style={{ width: `${percent}%` }} />
      </div>
    </div>
  );
}
