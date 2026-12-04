import type { ChangeEvent, FocusEvent } from "react";
import { Field, useFieldControl } from "./Field";
import styles from "./TextField.module.css";

export type TextFieldType = "text" | "number" | "search" | "email" | "url" | "password" | "multiline";

type TextElement = HTMLInputElement | HTMLTextAreaElement;

interface ControlProps {
  /** `multiline` is a textarea. */
  type?: TextFieldType;
  value?: string;
  defaultValue?: string;
  placeholder?: string;
  name?: string;
  required?: boolean;
  disabled?: boolean;
  readOnly?: boolean;
  /** Ids, paths, globs and numbers: set in the data face. */
  data?: boolean;
  /** Visible lines for `multiline`. */
  rows?: number;
  autoComplete?: string;
  inputMode?: "text" | "numeric" | "decimal" | "search" | "email" | "url";
  onChange?: (value: string, event: ChangeEvent<TextElement>) => void;
  onBlur?: (event: FocusEvent<TextElement>) => void;
}

export interface TextFieldProps extends ControlProps {
  label: string;
  hint?: string;
  error?: string;
  id?: string;
  labelHidden?: boolean;
}

/** Text with its label, hint and error. Every text input in the product is one of these. */
export function TextField({ label, hint, error, id, labelHidden, ...control }: TextFieldProps) {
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
      <TextControl {...control} />
    </Field>
  );
}

function TextControl({ type = "text", data = false, rows = 4, onChange, ...rest }: ControlProps) {
  const field = useFieldControl();
  const common = {
    ...rest,
    id: field?.id,
    className: styles.input,
    "data-face": data ? "data" : undefined,
    "aria-invalid": field?.invalid || undefined,
    "aria-describedby": field?.describedBy,
    onChange: onChange ? (event: ChangeEvent<TextElement>) => onChange(event.target.value, event) : undefined,
  };
  if (type === "multiline") return <textarea {...common} rows={rows} />;
  return <input {...common} type={type} />;
}
