import { useLayoutEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import { Button } from "./Button";
import { Loader } from "./Loader";
import styles from "./LogView.module.css";
import { VisuallyHidden } from "./VisuallyHidden";

export interface LogViewProps {
  /** The output so far, one entry per line. New lines are appended at the end. */
  lines: readonly string[];
  /** Names the log for assistive technology: "Gate output, attempt 2". */
  label: string;
  /**
   * Stay at the newest line as lines arrive, while the person is at the bottom.
   * Scrolling up stops following and offers "Jump to latest". Default true.
   */
  follow?: boolean;
  /** Line numbers in the margin. They are not part of copied text. Default true. */
  lineNumbers?: boolean;
  /** Wrap long lines. Default false: the log scrolls sideways inside itself. */
  wrap?: boolean;
  /** Visible height in lines; longer output scrolls. Default 20. */
  maxLines?: number;
  /** Shown while there are no lines. */
  empty?: string;
  /** More output is on its way: shows "Receiving output" under the log. */
  streaming?: boolean;
  /** Announce new lines to screen readers. Off by default: a streaming log would flood them. */
  live?: boolean;
}

/** How close to the bottom, in px, still counts as "at the bottom". */
const bottomSlack = 4;

/** Lines that look like failures: "error", "fail…", "panic:", in any case. */
const errorPattern = /\berror|\bfail|panic:/i;
/** "0 errors", "no failures": summaries of a clean run, not failures. */
const nonePattern = /\b(?:0|no|zero)\s+(?:errors?|fail(?:ures?|ed|s)?)\b/gi;

function looksLikeError(line: string): boolean {
  return errorPattern.test(line.replace(nonePattern, ""));
}

function atBottom(node: HTMLElement): boolean {
  return node.scrollHeight - node.scrollTop - node.clientHeight <= bottomSlack;
}

/** Streaming text in a sunken well: gate output, build logs. Follows new lines while the person is at the bottom. */
export function LogView({
  lines,
  label,
  follow = true,
  lineNumbers = true,
  wrap = false,
  maxLines = 20,
  empty = "No output yet.",
  streaming = false,
  live = false,
}: LogViewProps) {
  const scroller = useRef<HTMLDivElement>(null);
  const [pinned, setPinned] = useState(true);

  // After new lines render, keep the newest in view while following.
  useLayoutEffect(() => {
    const node = scroller.current;
    if (node && follow && pinned) node.scrollTop = node.scrollHeight;
  }, [lines, follow, pinned]);

  const rendered = useMemo(
    () =>
      lines.map((line, i) => {
        const error = looksLikeError(line);
        return (
          <li key={i} className={styles.line} data-level={error ? "error" : undefined}>
            {lineNumbers ? (
              <span className={styles.number} aria-hidden="true">
                {i + 1}
              </span>
            ) : null}
            <span className={styles.text}>
              {error ? (
                <span className={styles.prefix}>
                  <VisuallyHidden>error: </VisuallyHidden>
                </span>
              ) : null}
              {line}
            </span>
          </li>
        );
      }),
    [lines, lineNumbers],
  );

  function jumpToLatest() {
    const node = scroller.current;
    if (!node) return;
    node.scrollTop = node.scrollHeight;
    setPinned(true);
    // The button goes away: keep focus in the log rather than losing it to the page.
    node.focus();
  }

  const showJump = follow && !pinned && lines.length > 0;
  const digits = String(Math.max(lines.length, 1)).length;

  return (
    <div className={styles.frame}>
      {/* Scrolls inside itself, so it must be reachable by keyboard. */}
      <div
        ref={scroller}
        className={styles.scroller}
        role="log"
        aria-label={label}
        aria-live={live ? "polite" : "off"}
        // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
        tabIndex={0}
        data-wrap={wrap || undefined}
        style={{ "--log-lines": Math.max(1, maxLines) } as CSSProperties}
        onScroll={(event) => {
          const next = atBottom(event.currentTarget);
          if (next !== pinned) setPinned(next);
        }}
      >
        {lines.length === 0 ? (
          <p className={styles.empty}>{empty}</p>
        ) : (
          <ol className={styles.lines} data-numbers={lineNumbers || undefined} data-digits={Math.min(digits, 7)}>
            {rendered}
          </ol>
        )}
      </div>
      {streaming || showJump ? (
        <div className={styles.bar}>
          {streaming ? (
            <span className={styles.streaming}>
              <Loader label="Receiving output" />
              <span aria-hidden="true">Receiving output</span>
            </span>
          ) : (
            <span />
          )}
          {showJump ? (
            <Button size="sm" icon="chevron-down" onClick={jumpToLatest}>
              Jump to latest
            </Button>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
