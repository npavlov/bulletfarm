import { useEffect, useRef, type ReactNode } from "react";
import styles from "./Banner.module.css";
import { PixelIcon } from "./PixelIcon";
import type { BannerTone } from "./types";

export interface BannerProps {
  /** wait: something to know · bad: something broken · idle: a mode, such as read-only. */
  tone: BannerTone;
  /** One sentence: what is true and, when it helps, what to do. */
  children: ReactNode;
  /** One small action, such as a Button with size="sm". */
  action?: ReactNode;
  /** Move focus to this banner when its message appears or changes. */
  focusOnChange?: boolean;
}

const words: Record<BannerTone, string> = {
  wait: "Heads up",
  bad: "Problem",
  idle: "Note",
};

/** A standing condition of the whole app, under the top bar until it ends. */
export function Banner({ tone, children, action, focusOnChange = false }: BannerProps) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!focusOnChange || !ref.current) return;
    ref.current.focus({ preventScroll: true });
    ref.current.scrollIntoView?.({ block: "nearest" });
  }, [focusOnChange, children]);
  return (
    <div ref={ref} className={styles.banner} data-tone={tone} role={tone === "bad" ? "alert" : "status"} tabIndex={focusOnChange ? -1 : undefined}>
      <span className={styles.word}>
        {tone === "bad" ? <PixelIcon name="alert" size="sm" color="inherit" /> : null}
        {words[tone]}
      </span>
      <span className={styles.message}>{children}</span>
      {action ?? null}
    </div>
  );
}
