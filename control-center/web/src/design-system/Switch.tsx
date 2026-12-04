import { useControllable } from "./internal";
import styles from "./Switch.module.css";

export interface SwitchProps {
  /** What it turns on: "Review new merge requests". */
  label: string;
  /** A fuller name for assistive technology when the visible label is short and repeats: "Review acme/storefront". */
  accessibleLabel?: string;
  checked?: boolean;
  defaultChecked?: boolean;
  disabled?: boolean;
  /** Words shown beside the track, so the state never rests on colour. */
  stateWords?: { on: string; off: string };
  onChange?: (checked: boolean) => void;
}

/** On/off that applies at once, with no save step: a review order, automatic mode. */
export function Switch({
  label,
  accessibleLabel,
  checked,
  defaultChecked = false,
  disabled = false,
  stateWords = { on: "on", off: "off" },
  onChange,
}: SwitchProps) {
  const [on, setOn] = useControllable(checked, defaultChecked, onChange);
  return (
    <button
      type="button"
      role="switch"
      aria-checked={on}
      aria-label={accessibleLabel}
      className={styles.switch}
      disabled={disabled}
      onClick={() => setOn(!on)}
    >
      <span className={styles.track} aria-hidden="true">
        <span className={styles.knob} />
      </span>
      <span>{label}</span>
      <span className={styles.state} aria-hidden="true">
        {on ? stateWords.on : stateWords.off}
      </span>
    </button>
  );
}
