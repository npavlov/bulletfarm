import { useEffect, useId, useRef, type ChangeEvent } from "react";
import styles from "./Checkbox.module.css";
import { PixelIcon } from "./PixelIcon";

export interface CheckboxProps {
  label: string;
  hint?: string;
  error?: string;
  checked?: boolean;
  defaultChecked?: boolean;
  /** Some, not all, of a group are checked. */
  indeterminate?: boolean;
  name?: string;
  value?: string;
  required?: boolean;
  disabled?: boolean;
  onChange?: (checked: boolean, event: ChangeEvent<HTMLInputElement>) => void;
}

/** A yes/no choice that is saved with a form. For a setting that applies at once, use Switch. */
export function Checkbox({ label, hint, error, indeterminate = false, onChange, disabled, ...rest }: CheckboxProps) {
  const id = useId();
  const ref = useRef<HTMLInputElement>(null);
  const messageId = `${id}-message`;

  useEffect(() => {
    if (ref.current) ref.current.indeterminate = indeterminate;
  }, [indeterminate]);

  return (
    <div className={styles.root}>
      <label className={styles.row} data-disabled={disabled || undefined}>
        <input
          {...rest}
          ref={ref}
          type="checkbox"
          className={styles.input}
          disabled={disabled}
          aria-invalid={error ? true : undefined}
          aria-describedby={error || hint ? messageId : undefined}
          onChange={onChange ? (event) => onChange(event.target.checked, event) : undefined}
        />
        <span className={styles.box} aria-hidden="true">
          <span className={styles.mark}>
            <PixelIcon name={indeterminate ? "more" : "check"} size="sm" color="inherit" />
          </span>
        </span>
        <span>{label}</span>
      </label>
      {error ? (
        <p id={messageId} className={styles.error}>
          {error}
        </p>
      ) : hint ? (
        <p id={messageId} className={styles.hint}>
          {hint}
        </p>
      ) : null}
    </div>
  );
}
