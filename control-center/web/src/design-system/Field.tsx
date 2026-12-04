import { createContext, useContext, useId, type ReactNode } from "react";
import styles from "./Field.module.css";
import { PixelIcon } from "./PixelIcon";
import { VisuallyHidden } from "./VisuallyHidden";

export interface FieldControl {
  /** Put on the control: the label points at it. */
  id: string;
  /** The label's own id, for controls that are groups (aria-labelledby). */
  labelId: string;
  /** Hint or error, for aria-describedby. */
  describedBy: string | undefined;
  invalid: boolean;
  required: boolean;
  disabled: boolean;
}

const FieldContext = createContext<FieldControl | null>(null);

/** The control's ids and state when it sits inside a Field; null otherwise. */
export function useFieldControl(): FieldControl | null {
  return useContext(FieldContext);
}

export interface FieldProps {
  label: string;
  /** Explains the format. Replaced by `error` when there is one. */
  hint?: string;
  /** What is wrong and how to fix it: "Enter a number of tokens, for example 2000000." */
  error?: string;
  required?: boolean;
  disabled?: boolean;
  /** Hides the label visually; it is still read out. For a search box with its own placeholder. */
  labelHidden?: boolean;
  /**
   * `control` (default) for one input: the label is a <label>. `group` for a
   * control made of several buttons (SegmentedControl): the label names the group.
   */
  kind?: "control" | "group";
  id?: string;
  children: ReactNode;
}

/** Label, hint and error around any control. Every control sits in one. */
export function Field({
  label,
  hint,
  error,
  required = false,
  disabled = false,
  labelHidden = false,
  kind = "control",
  id,
  children,
}: FieldProps) {
  const auto = useId();
  const controlId = id ?? `${auto}-control`;
  const labelId = `${auto}-label`;
  const messageId = `${auto}-message`;
  const message = error ?? hint;

  const text = (
    <>
      {label}
      {required ? <span className={styles.required}> (required)</span> : null}
    </>
  );
  const labelElement =
    kind === "control" ? (
      <label id={labelId} htmlFor={controlId} className={styles.label}>
        {text}
      </label>
    ) : (
      <span id={labelId} className={styles.label}>
        {text}
      </span>
    );

  return (
    <div className={styles.field} data-disabled={disabled || undefined}>
      {labelHidden ? <VisuallyHidden>{labelElement}</VisuallyHidden> : labelElement}
      <FieldContext.Provider
        value={{
          id: controlId,
          labelId,
          describedBy: message ? messageId : undefined,
          invalid: Boolean(error),
          required,
          disabled,
        }}
      >
        {children}
      </FieldContext.Provider>
      {error ? (
        <p id={messageId} className={styles.error}>
          <PixelIcon name="alert" size="sm" color="inherit" />
          <span>{error}</span>
        </p>
      ) : hint ? (
        <p id={messageId} className={styles.hint}>
          {hint}
        </p>
      ) : null}
    </div>
  );
}
