import { useRef, useState, type ClipboardEvent, type KeyboardEvent } from "react";
import { Field, useFieldControl } from "./Field";
import { IconButton } from "./IconButton";
import { useControllable } from "./internal";
import styles from "./TagInput.module.css";
import { VisuallyHidden } from "./VisuallyHidden";

export interface TagInputProps {
  /** Names the list: "Authors", "Paths". Also used in each remove button's name. */
  label: string;
  /** Explains the format. Replaced by an error when there is one. */
  hint?: string;
  /** What is wrong with the list as a whole. Shown in place of a rejected tag's message. */
  error?: string;
  required?: boolean;
  disabled?: boolean;
  /** Hides the label visually; it is still read out. */
  labelHidden?: boolean;
  id?: string;
  /** The tags, when the list is controlled. */
  value?: string[];
  /** The starting tags, when the list is not controlled. */
  defaultValue?: string[];
  /** Called with the whole new list whenever a tag is added or removed. */
  onChange?: (next: string[]) => void;
  /** Globs, ids and usernames: set in the data face. */
  data?: boolean;
  placeholder?: string;
  /** Checks a tag before it is added. Return a message to refuse it: it shows as the field's error. */
  validate?: (tag: string) => string | undefined;
}

/** A list of short strings in a filter: authors, labels, path globs. Enter or a comma adds one. */
export function TagInput({ label, hint, error, required = false, disabled = false, labelHidden, id, ...control }: TagInputProps) {
  const [problem, setProblem] = useState<string | undefined>(undefined);
  return (
    <Field
      label={label}
      hint={hint}
      error={error ?? problem}
      required={required}
      disabled={disabled}
      labelHidden={labelHidden}
      id={id}
    >
      <TagControl {...control} label={label} required={required} disabled={disabled} onProblem={setProblem} />
    </Field>
  );
}

interface TagControlProps extends Omit<TagInputProps, "hint" | "error" | "labelHidden" | "id"> {
  onProblem: (message: string | undefined) => void;
}

function TagControl({
  label,
  required,
  disabled,
  value,
  defaultValue,
  onChange,
  data = false,
  placeholder,
  validate,
  onProblem,
}: TagControlProps) {
  const field = useFieldControl();
  const [tags, setTags] = useControllable<string[]>(value, defaultValue ?? [], onChange);
  const [text, setText] = useState("");
  const [announcement, setAnnouncement] = useState("");
  const inputRef = useRef<HTMLInputElement>(null);

  /** Adds what it can from `pieces`; returns the pieces that were refused, to stay in the input. */
  function add(pieces: string[]): string[] {
    const added: string[] = [];
    const already: string[] = [];
    const refused: string[] = [];
    let message: string | undefined;
    for (const raw of pieces) {
      const tag = raw.trim();
      if (!tag) continue;
      if (tags.includes(tag) || added.includes(tag)) {
        already.push(tag);
        continue;
      }
      const why = validate?.(tag);
      if (why) {
        message ??= why;
        refused.push(tag);
        continue;
      }
      added.push(tag);
    }
    if (added.length > 0) setTags([...tags, ...added]);
    onProblem(message);
    const said: string[] = [];
    if (added.length > 0) said.push(`Added ${added.join(", ")}.`);
    if (already.length > 0) said.push(`${already.join(", ")} already in the list.`);
    if (message) said.push(message);
    if (said.length > 0) setAnnouncement(said.join(" "));
    return refused;
  }

  function commit(pieces: string[]) {
    setText(add(pieces).join(", "));
  }

  function remove(index: number) {
    const tag = tags[index];
    if (tag === undefined) return;
    setTags(tags.filter((_, i) => i !== index));
    setAnnouncement(`Removed ${tag}.`);
    onProblem(undefined);
  }

  function onKeyDown(event: KeyboardEvent<HTMLInputElement>) {
    if (event.key === "Enter") {
      event.preventDefault();
      commit([text]);
    } else if (event.key === "Backspace" && text === "" && tags.length > 0) {
      event.preventDefault();
      remove(tags.length - 1);
    }
  }

  function onInputChange(next: string) {
    onProblem(undefined);
    // A comma ends a tag. Handled here rather than on keydown, so phone keyboards work too.
    if (next.includes(",")) {
      const pieces = next.split(",");
      const rest = pieces.pop() ?? "";
      const refused = add(pieces);
      setText([...refused, rest.trimStart()].filter(Boolean).join(", "));
      return;
    }
    setText(next);
  }

  function onPaste(event: ClipboardEvent<HTMLInputElement>) {
    const pasted = event.clipboardData.getData("text");
    if (!/[,\n]/.test(pasted)) return;
    event.preventDefault();
    commit(`${text}${pasted}`.split(/[,\n]/));
  }

  return (
    <div
      className={styles.box}
      data-invalid={field?.invalid || undefined}
      data-disabled={disabled || undefined}
      data-face={data ? "data" : undefined}
    >
      {tags.length > 0 ? (
        <ul className={styles.tags} aria-label={label}>
          {tags.map((tag, index) => (
            <li key={`${index}:${tag}`} className={styles.tag}>
              <span className={styles.text}>{tag}</span>
              <IconButton
                label={`Remove ${label}: ${tag}`}
                icon="close"
                tone="ghost"
                size="sm"
                disabled={disabled}
                onClick={() => {
                  remove(index);
                  inputRef.current?.focus();
                }}
              />
            </li>
          ))}
        </ul>
      ) : null}
      <input
        ref={inputRef}
        id={field?.id}
        type="text"
        className={styles.input}
        value={text}
        placeholder={placeholder}
        disabled={disabled}
        autoComplete="off"
        enterKeyHint="enter"
        aria-invalid={field?.invalid || undefined}
        aria-required={required || undefined}
        aria-describedby={field?.describedBy}
        onChange={(event) => onInputChange(event.target.value)}
        onKeyDown={onKeyDown}
        onPaste={onPaste}
        onBlur={() => {
          // A typed tag is kept when focus leaves, so it is not lost before a save.
          if (text.trim()) commit([text]);
        }}
      />
      <VisuallyHidden>
        <span role="status">{announcement}</span>
      </VisuallyHidden>
    </div>
  );
}
