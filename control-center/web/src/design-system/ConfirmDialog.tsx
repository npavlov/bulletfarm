import { useEffect, useRef, type ReactNode } from "react";
import { Button } from "./Button";
import { Dialog } from "./Dialog";

export interface ConfirmDialogProps {
  open: boolean;
  /** Names the thing: "Abort run 0413?" */
  title: string;
  /** The consequence, in a sentence: "The worktree is kept; the three hands stop now." */
  children: ReactNode;
  /** A verb for what happens: "Abort run". Never "OK". */
  confirmLabel: string;
  cancelLabel?: string;
  /** `danger` for anything that destroys work. Focus starts on Cancel. */
  tone?: "regular" | "danger";
  /** The action is running. */
  loading?: boolean;
  onConfirm: () => void;
  onCancel: () => void;
}

/** Asks before an action that cannot be taken back. */
export function ConfirmDialog({
  open,
  title,
  children,
  confirmLabel,
  cancelLabel = "Cancel",
  tone = "regular",
  loading = false,
  onConfirm,
  onCancel,
}: ConfirmDialogProps) {
  const cancelRef = useRef<HTMLButtonElement>(null);
  const confirmRef = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!open) return;
    (tone === "danger" ? cancelRef : confirmRef).current?.focus();
  }, [open, tone]);

  return (
    <Dialog
      open={open}
      onClose={onCancel}
      dismissible={!loading}
      title={title}
      actions={
        <>
          <Button ref={cancelRef} onClick={onCancel} disabled={loading}>
            {cancelLabel}
          </Button>
          <Button ref={confirmRef} tone={tone === "danger" ? "danger" : "primary"} loading={loading} onClick={onConfirm}>
            {confirmLabel}
          </Button>
        </>
      }
    >
      {children}
    </Dialog>
  );
}
