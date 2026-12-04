import {
  cloneElement,
  useCallback,
  useEffect,
  useId,
  useRef,
  useState,
  type FocusEvent,
  type KeyboardEvent,
  type ReactElement,
} from "react";
import styles from "./Tooltip.module.css";

/** How long the pointer rests on the trigger before the tooltip shows. Keyboard focus shows it at once. */
const hoverDelayMs = 400;

/** The props Tooltip adds to its trigger. The trigger's own handlers still run. */
interface TriggerProps {
  "aria-describedby"?: string;
  onFocus?: (event: FocusEvent<HTMLElement>) => void;
  onBlur?: (event: FocusEvent<HTMLElement>) => void;
  onKeyDown?: (event: KeyboardEvent<HTMLElement>) => void;
}

export interface TooltipProps {
  /** A short description of the trigger. Never the only place this information lives. */
  content: string;
  /** One focusable element, such as an IconButton. It is described by the tooltip. */
  children: ReactElement<TriggerProps>;
  /** Where the tooltip shows relative to the trigger. */
  placement?: "top" | "bottom";
}

/** A short description shown on hover and on keyboard focus. Escape hides it. */
export function Tooltip({ content, children, placement = "top" }: TooltipProps) {
  const id = useId();
  const [open, setOpen] = useState(false);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  const cancelTimer = useCallback(() => {
    if (timer.current) clearTimeout(timer.current);
    timer.current = null;
  }, []);

  const hide = useCallback(() => {
    cancelTimer();
    setOpen(false);
  }, [cancelTimer]);

  useEffect(() => cancelTimer, [cancelTimer]);

  // Shown by hover alone, focus is elsewhere: Escape anywhere still hides it.
  useEffect(() => {
    if (!open) return;
    function onDocumentKey(event: globalThis.KeyboardEvent) {
      if (event.key === "Escape") hide();
    }
    document.addEventListener("keydown", onDocumentKey);
    return () => document.removeEventListener("keydown", onDocumentKey);
  }, [open, hide]);

  const own = children.props;
  const describedBy = [own["aria-describedby"], id].filter(Boolean).join(" ");

  const trigger = cloneElement(children, {
    "aria-describedby": describedBy,
    onFocus: (event: FocusEvent<HTMLElement>) => {
      own.onFocus?.(event);
      cancelTimer();
      setOpen(true);
    },
    onBlur: (event: FocusEvent<HTMLElement>) => {
      own.onBlur?.(event);
      hide();
    },
    onKeyDown: (event: KeyboardEvent<HTMLElement>) => {
      own.onKeyDown?.(event);
      // Only an open tooltip takes Escape; otherwise it reaches a dialog underneath.
      if (event.key === "Escape" && open) {
        event.stopPropagation();
        hide();
      }
    },
  });

  return (
    // Pointer events only: the trigger inside is the focusable, keyboard-operable element.
    <span
      className={styles.anchor}
      onMouseEnter={() => {
        cancelTimer();
        timer.current = setTimeout(() => setOpen(true), hoverDelayMs);
      }}
      onMouseLeave={hide}
    >
      {trigger}
      <span id={id} role="tooltip" className={styles.tooltip} data-placement={placement} hidden={!open}>
        {content}
      </span>
    </span>
  );
}
