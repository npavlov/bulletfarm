import type { ChangeEvent } from "react";
import { Field, useFieldControl } from "./Field";
import { PixelIcon } from "./PixelIcon";
import styles from "./Select.module.css";

export interface SelectOption<T extends string = string> {
  value: T;
  label: string;
  disabled?: boolean;
}

interface ControlProps<T extends string> {
  options: readonly SelectOption<T>[];
  value?: T;
  defaultValue?: T;
  /** A first, empty choice such as "Choose a repository". */
  placeholder?: string;
  name?: string;
  required?: boolean;
  disabled?: boolean;
  onChange?: (value: T, event: ChangeEvent<HTMLSelectElement>) => void;
}

export interface SelectProps<T extends string = string> extends ControlProps<T> {
  label: string;
  hint?: string;
  error?: string;
  id?: string;
  labelHidden?: boolean;
}

/** One choice from a list longer than four. For two to four, use SegmentedControl. */
export function Select<T extends string = string>({ label, hint, error, id, labelHidden, ...control }: SelectProps<T>) {
  return (
    <Field
      label={label}
      hint={hint}
      error={error}
      required={control.required}
      disabled={control.disabled}
      labelHidden={labelHidden}
      id={id}
    >
      <SelectControl {...control} />
    </Field>
  );
}

function SelectControl<T extends string>({ options, placeholder, onChange, defaultValue, value, ...rest }: ControlProps<T>) {
  const field = useFieldControl();
  return (
    <span className={styles.wrap}>
      <select
        {...rest}
        value={value}
        defaultValue={value === undefined ? (defaultValue ?? (placeholder ? "" : undefined)) : undefined}
        id={field?.id}
        className={styles.select}
        aria-invalid={field?.invalid || undefined}
        aria-describedby={field?.describedBy}
        onChange={onChange ? (event) => onChange(event.target.value as T, event) : undefined}
      >
        {placeholder ? (
          <option value="" disabled>
            {placeholder}
          </option>
        ) : null}
        {options.map((option) => (
          <option key={option.value} value={option.value} disabled={option.disabled}>
            {option.label}
          </option>
        ))}
      </select>
      <span className={styles.chevron} aria-hidden="true">
        <PixelIcon name="chevron-down" size="sm" color="inherit" />
      </span>
    </span>
  );
}
