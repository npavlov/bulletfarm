import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { IconButton } from "./IconButton";
import styles from "./Toast.module.css";
import type { ToastTone } from "./types";

const words: Record<ToastTone, string> = {
  ok: "Done",
  bad: "Failed",
  idle: "Note",
};

export interface ToastProps {
  tone: ToastTone;
  /** What happened, in one sentence: "Review order for acme/storefront enabled." */
  children: ReactNode;
  onDismiss?: () => void;
}

/** One notice of something that just happened. Usually shown through useToast(). */
export function Toast({ tone, children, onDismiss }: ToastProps) {
  return (
    <div className={styles.toast} data-tone={tone} role={tone === "bad" ? "alert" : "status"}>
      <span className={styles.word}>{words[tone]}</span>
      <span className={styles.message}>{children}</span>
      {onDismiss ? <IconButton label="Dismiss" icon="close" tone="ghost" size="sm" onClick={onDismiss} /> : null}
    </div>
  );
}

interface ToastEntry {
  id: number;
  tone: ToastTone;
  message: string;
}

export interface ToastApi {
  /** Shows a toast. Failures stay until dismissed; others leave after `durationMs` (default 6 s). */
  show: (tone: ToastTone, message: string, options?: { durationMs?: number }) => void;
}

const ToastContext = createContext<ToastApi | null>(null);

/** Shows toasts from anywhere below it. Put one at the root of the app. */
export function ToastProvider({ children }: { children: ReactNode }) {
  const [toasts, setToasts] = useState<ToastEntry[]>([]);
  const nextId = useRef(1);
  const timers = useRef(new Map<number, ReturnType<typeof setTimeout>>());

  const dismiss = useCallback((id: number) => {
    setToasts((list) => list.filter((t) => t.id !== id));
    const timer = timers.current.get(id);
    if (timer) clearTimeout(timer);
    timers.current.delete(id);
  }, []);

  const show = useCallback<ToastApi["show"]>(
    (tone, message, options) => {
      const id = nextId.current++;
      setToasts((list) => [...list, { id, tone, message }]);
      if (tone !== "bad") {
        timers.current.set(
          id,
          setTimeout(() => dismiss(id), options?.durationMs ?? 6000),
        );
      }
    },
    [dismiss],
  );

  useEffect(() => {
    const all = timers.current;
    return () => all.forEach((timer) => clearTimeout(timer));
  }, []);

  const api = useMemo(() => ({ show }), [show]);

  return (
    <ToastContext.Provider value={api}>
      {children}
      <ol className={styles.region} aria-label="Notifications" aria-live="polite">
        {toasts.map((t) => (
          <li key={t.id}>
            <Toast tone={t.tone} onDismiss={() => dismiss(t.id)}>
              {t.message}
            </Toast>
          </li>
        ))}
      </ol>
    </ToastContext.Provider>
  );
}

/** The toast API. Must be used below a ToastProvider. */
export function useToast(): ToastApi {
  const api = useContext(ToastContext);
  if (!api) throw new Error("useToast must be used inside a ToastProvider");
  return api;
}
