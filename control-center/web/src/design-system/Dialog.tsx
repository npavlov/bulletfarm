import { useEffect, useId, useRef, type ReactNode } from "react";
import styles from "./Dialog.module.css";
import { IconButton } from "./IconButton";

export interface DialogProps {
  open: boolean;
  /** Escape, the close button and a click outside all call this. */
  onClose: () => void;
  /** Twenty characters or fewer, in the display face. */
  title: string;
  children: ReactNode;
  /** Buttons at the bottom right. The primary one last. */
  actions?: ReactNode;
  /** Disable Escape, backdrop and Close while an action cannot be interrupted safely. */
  dismissible?: boolean;
  /** `lg` for long forms and editors: the clarifying questions, the design editor. Default `md`. */
  size?: "md" | "lg";
}

/**
 * Puts focus back on the control that opened a dialog, once it closes or is
 * removed, unless the person has already moved focus somewhere else on the page.
 */
function returnFocus(opener: HTMLElement | null, dialog: HTMLDialogElement | null) {
  if (!opener || !opener.isConnected) return;
  const active = document.activeElement;
  const lost = !active || active === document.body || (dialog !== null && dialog.contains(active));
  if (lost) opener.focus();
}

/** A modal window over the page. Focus stays inside it until it closes, then returns to the control that opened it. */
export function Dialog({ open, onClose, title, children, actions, dismissible = true, size = "md" }: DialogProps) {
  const ref = useRef<HTMLDialogElement>(null);
  const opener = useRef<HTMLElement | null>(null);
  const titleId = useId();

  useEffect(() => {
    const dialog = ref.current;
    if (!dialog) return;
    if (open && !dialog.open) {
      const active = document.activeElement;
      opener.current = active instanceof HTMLElement && active !== document.body && !dialog.contains(active) ? active : null;
      dialog.showModal();
    }
    if (!open && dialog.open) {
      dialog.close();
      returnFocus(opener.current, dialog);
      opener.current = null;
    }
  }, [open]);

  // A screen that removes an open dialog (rather than closing it) gets focus back too.
  useEffect(() => {
    const dialog = ref.current;
    return () => {
      if (opener.current) returnFocus(opener.current, dialog);
    };
  }, []);

  return (
    // The dialog element handles Escape (cancel) itself; a click on its backdrop lands on the dialog.
    // eslint-disable-next-line jsx-a11y/click-events-have-key-events, jsx-a11y/no-noninteractive-element-interactions
    <dialog
      ref={ref}
      className={styles.dialog}
      data-size={size}
      aria-labelledby={titleId}
      onCancel={(event) => {
        event.preventDefault();
        if (dismissible) onClose();
      }}
      onClick={(event) => {
        if (dismissible && event.target === event.currentTarget) onClose();
      }}
    >
      {open ? (
        <>
          <header className={styles.head}>
            <h2 id={titleId} className={styles.title}>
              {title}
            </h2>
            <IconButton label="Close" icon="close" tone="ghost" size="sm" onClick={onClose} disabled={!dismissible} />
          </header>
          <div className={styles.body}>{children}</div>
          {actions ? <footer className={styles.foot}>{actions}</footer> : null}
        </>
      ) : null}
    </dialog>
  );
}
