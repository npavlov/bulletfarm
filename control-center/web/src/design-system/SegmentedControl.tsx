import { useRef, type KeyboardEvent } from "react";
import { useFieldControl } from "./Field";
import { nextIndex, useControllable } from "./internal";
import styles from "./SegmentedControl.module.css";

export interface SegmentOption<T extends string> {
  value: T;
  label: string;
  disabled?: boolean;
}

/** Two to four choices. More than four is a Select. */
export type SegmentOptions<T extends string> =
  | readonly [SegmentOption<T>, SegmentOption<T>]
  | readonly [SegmentOption<T>, SegmentOption<T>, SegmentOption<T>]
  | readonly [SegmentOption<T>, SegmentOption<T>, SegmentOption<T>, SegmentOption<T>];

export interface SegmentedControlProps<T extends string> {
  /** Names the choice for assistive technology. Inside a Field (kind="group"), the Field's label is used instead. */
  label: string;
  options: SegmentOptions<T>;
  value?: T;
  defaultValue?: T;
  size?: "sm" | "md";
  disabled?: boolean;
  onChange?: (value: T) => void;
}

/** Two to four exclusive choices, all visible: manual / automatic, GitHub / GitLab. */
export function SegmentedControl<T extends string>({
  label,
  options,
  value,
  defaultValue,
  size = "md",
  disabled = false,
  onChange,
}: SegmentedControlProps<T>) {
  const field = useFieldControl();
  const [selected, setSelected] = useControllable<T>(value, defaultValue ?? options[0].value, onChange);
  const refs = useRef<(HTMLButtonElement | null)[]>([]);
  const enabled = options.map((o) => !(disabled || o.disabled));
  const selectedIndex = options.findIndex((o) => o.value === selected);
  const tabStop = selectedIndex >= 0 && enabled[selectedIndex] ? selectedIndex : enabled.indexOf(true);

  function onKeyDown(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    let next = nextIndex(event.key, index, options.length);
    if (next === null) return;
    event.preventDefault();
    // Skip disabled options, in the direction of travel.
    const step = event.key === "ArrowLeft" || event.key === "ArrowUp" || event.key === "End" ? -1 : 1;
    for (let tries = 0; tries < options.length && !enabled[next]; tries += 1) {
      next = (next + step + options.length) % options.length;
    }
    const option = options[next];
    if (!option || !enabled[next]) return;
    setSelected(option.value);
    refs.current[next]?.focus();
  }

  return (
    <div
      role="radiogroup"
      className={styles.group}
      data-size={size}
      aria-label={field ? undefined : label}
      aria-labelledby={field?.labelId}
      aria-describedby={field?.describedBy}
      aria-disabled={disabled || undefined}
    >
      {options.map((option, index) => (
        <button
          key={option.value}
          ref={(el) => {
            refs.current[index] = el;
          }}
          type="button"
          role="radio"
          aria-checked={option.value === selected}
          tabIndex={index === tabStop ? 0 : -1}
          disabled={!enabled[index]}
          className={styles.option}
          onClick={() => setSelected(option.value)}
          onKeyDown={(event) => onKeyDown(event, index)}
        >
          {option.label}
        </button>
      ))}
    </div>
  );
}
