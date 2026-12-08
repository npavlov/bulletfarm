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

/** A modal window over the page. Focus stays inside it until it closes, then returns. */
export function Dialog({ open, onClose, title, children, actions, dismissible = true, size = "md" }: DialogProps) {
  const ref = useRef<HTMLDialogElement>(null);
  const titleId = useId();

  useEffect(() => {
    const dialog = ref.current;
    if (!dialog) return;
    if (open && !dialog.open) dialog.showModal();
    if (!open && dialog.open) dialog.close();
  }, [open]);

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
