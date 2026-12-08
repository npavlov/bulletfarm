import { useEffect, useRef, type ReactNode } from "react";
import styles from "./Banner.module.css";
import { Disclosure } from "./Disclosure";
import { Mono } from "./Mono";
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
  /** Replaces the tone's word: "Next" for a run's next step. */
  title?: string;
  /** Who it waits for and, when useful, since when. Under the message, or after it on the same line when compact. */
  meta?: ReactNode;
  /**
   * Detail behind the one-sentence message, under a collapsed `detailLabel`. A string
   * (gc's output) is shown as a `Mono` block; anything else is shown as given, such as
   * a `LogView` with the actions that resolve it.
   */
  detail?: ReactNode;
  /** Names the detail when it is not technical: "CLI equivalent". Default "Technical details". */
  detailLabel?: string;
  /**
   * regular: a filled strip for a standing condition of the app.
   * compact: one quiet line on the page's surface, the tone only on its word, for a
   * run's Next line that sits above content the person reads.
   */
  density?: "regular" | "compact";
}

const words: Record<BannerTone, string> = {
  wait: "Heads up",
  bad: "Problem",
  idle: "Note",
};

/** A standing condition of the whole app, under the top bar until it ends. */
export function Banner({
  tone, children, action, focusOnChange = false, title, meta, detail, detailLabel = "Technical details", density = "regular",
}: BannerProps) {
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!focusOnChange || !ref.current) return;
    ref.current.focus({ preventScroll: true });
    ref.current.scrollIntoView?.({ block: "nearest" });
  }, [focusOnChange, children]);
  return (
    <div ref={ref} className={styles.banner} data-tone={tone} data-density={density} role={tone === "bad" ? "alert" : "status"}
      tabIndex={focusOnChange ? -1 : undefined}>
      <span className={styles.word}>
        {tone === "bad" ? <PixelIcon name="alert" size="sm" color="inherit" /> : null}
        {title ?? words[tone]}
      </span>
      {meta ? (
        <span className={styles.body}>
          <span className={styles.message}>{children}</span>
          <span className={styles.meta}>{meta}</span>
        </span>
      ) : (
        <span className={styles.message}>{children}</span>
      )}
      {action ?? null}
      {detail ? (
        <div className={styles.detail}>
          <Disclosure variant="inline" summary={detailLabel}>
            {typeof detail === "string" ? (
              <Mono variant="block" label={detailLabel}>
                {detail}
              </Mono>
            ) : detail}
          </Disclosure>
        </div>
      ) : null}
    </div>
  );
}
