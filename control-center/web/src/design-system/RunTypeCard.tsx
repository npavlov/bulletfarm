import styles from "./RunTypeCard.module.css";
import { PixelIcon, type PixelIconName } from "./PixelIcon";

export type RunTypeCardKind = "feature" | "qa" | "review";

export interface RunTypeCardProps {
  kind: RunTypeCardKind;
  /** What this run does. */
  description: string;
  /** The artifact or recorded outcome the operator receives. */
  result: string;
  /** For an automation: what starts it ("A draft becomes ready for review"). */
  trigger?: string;
  selected?: boolean;
  onSelect?: () => void;
  disabled?: boolean;
}

const names: Record<RunTypeCardKind, string> = {
  feature: "Feature",
  qa: "AI Manual QA",
  review: "Code Review",
};

const icons: Record<RunTypeCardKind, PixelIconName> = {
  feature: "architect",
  qa: "check",
  review: "witness",
};

/** An illustrated choice of run track or automation, including its trigger (automations) and the result it produces. */
export function RunTypeCard({ kind, description, result, trigger, selected = false, onSelect, disabled }: RunTypeCardProps) {
  return (
    <button
      type="button"
      className={styles.card}
      aria-pressed={selected}
      onClick={onSelect}
      disabled={disabled}
    >
      <span className={styles.head}>
        <PixelIcon name={icons[kind]} size="lg" />
        <span className={styles.title}>{names[kind]}</span>
      </span>
      <span className={styles.description}>{description}</span>
      {trigger ? <span className={styles.result}><strong>Trigger:</strong> {trigger}</span> : null}
      <span className={styles.result}><strong>Result:</strong> {result}</span>
      <span className={styles.choice}>{selected ? "Selected" : "Choose"}</span>
    </button>
  );
}
