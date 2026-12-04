import { useRef, useState } from "react";
import { Button } from "./Button";
import styles from "./Mono.module.css";
import { VisuallyHidden } from "./VisuallyHidden";

export interface MonoProps {
  /** The id, path or command. */
  children: string;
  /** `block` is for something a person will copy: it has a copy button. */
  variant?: "inline" | "block";
  /** Names the block for assistive technology: "Command". */
  label?: string;
}

type CopyState = "idle" | "copied" | "manual";

const copyWords: Record<CopyState, string> = {
  idle: "Copy",
  copied: "Copied",
  manual: "Press Ctrl+C",
};

/** Ids, paths and commands in the data face. Inline in a sentence, or a block with a copy button. */
export function Mono({ children, variant = "inline", label = "Code" }: MonoProps) {
  const [copy, setCopy] = useState<CopyState>("idle");
  const codeRef = useRef<HTMLPreElement>(null);

  if (variant === "inline") return <code className={styles.inline}>{children}</code>;

  function selectText() {
    const node = codeRef.current;
    const selection = window.getSelection();
    if (!node || !selection) return;
    const range = document.createRange();
    range.selectNodeContents(node);
    selection.removeAllRanges();
    selection.addRange(range);
  }

  async function onCopy() {
    try {
      if (!navigator.clipboard) throw new Error("no clipboard");
      await navigator.clipboard.writeText(children);
      setCopy("copied");
    } catch {
      // No clipboard access (an insecure origin, a denied permission): select it for the person.
      selectText();
      setCopy("manual");
    }
  }

  return (
    <div className={styles.block}>
      {/* Scrolls sideways inside itself, so it must be reachable by keyboard. */}
      {/* eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex */}
      <pre ref={codeRef} className={styles.code} tabIndex={0} role="region" aria-label={label}>
        <code>{children}</code>
      </pre>
      <span className={styles.copy}>
        <Button size="sm" tone="ghost" icon="copy" onClick={onCopy}>
          {copyWords[copy]}
        </Button>
      </span>
      <VisuallyHidden>
        <span role="status">{copy === "copied" ? "Copied to the clipboard" : copy === "manual" ? "Selected. Press Ctrl+C to copy." : ""}</span>
      </VisuallyHidden>
    </div>
  );
}
