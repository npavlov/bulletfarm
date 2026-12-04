import { useId, useMemo } from "react";
import styles from "./Diff.module.css";
import { countChanges, parsePatch, type DiffLine } from "./diffParse";
import { formatNumber, useControllable } from "./internal";
import { Pill } from "./Pill";
import { PixelIcon } from "./PixelIcon";
import type { StateTone } from "./types";
import { VisuallyHidden } from "./VisuallyHidden";

export type DiffStatus = "added" | "modified" | "deleted" | "renamed";

export interface DiffProps {
  /** The file's path, after the change. */
  path: string;
  /** The file's path before a rename. Shown as "old → new" when `status` is "renamed". */
  oldPath?: string;
  /** A unified diff for this one file. Header lines are skipped; the @@ hunks are shown. */
  patch: string;
  /** What happened to the file, as a word in the header. Default "modified". */
  status?: DiffStatus;
  /** A binary file: a message is shown instead of lines. */
  binary?: boolean;
  /** Collapsed to its header. Controlled: pair with `onCollapsedChange`. */
  collapsed?: boolean;
  /** Collapsed at first. Default: collapsed when the diff has more lines than `collapseAbove`. */
  defaultCollapsed?: boolean;
  /** Called when the header button opens or collapses the diff. */
  onCollapsedChange?: (collapsed: boolean) => void;
  /** A diff with more lines than this starts collapsed. Default 400. */
  collapseAbove?: number;
}

const statusTone: Record<DiffStatus, StateTone> = {
  added: "ok",
  modified: "idle",
  deleted: "bad",
  renamed: "idle",
};

const signs: Record<DiffLine["kind"], string> = { add: "+", del: "−", context: " ", note: "" };
const signWords: Partial<Record<DiffLine["kind"], string>> = { add: "added", del: "removed" };

/** One file's changes: a header with the path, status and counts, and its lines in a table that scrolls sideways inside itself. */
export function Diff({
  path,
  oldPath,
  patch,
  status = "modified",
  binary = false,
  collapsed,
  defaultCollapsed,
  onCollapsedChange,
  collapseAbove = 400,
}: DiffProps) {
  const id = useId();
  const hunks = useMemo(() => (binary ? [] : parsePatch(patch)), [binary, patch]);
  const { added, removed } = useMemo(() => countChanges(hunks), [hunks]);
  const lineCount = hunks.reduce((sum, hunk) => sum + hunk.lines.length, 0);
  const large = lineCount > collapseAbove;
  const [isCollapsed, setCollapsed] = useControllable(collapsed, defaultCollapsed ?? large, onCollapsedChange);

  const renamed = status === "renamed" && oldPath && oldPath !== path;
  const pathId = `${id}-path`;
  const bodyId = `${id}-body`;
  const captionId = `${id}-caption`;

  let body = null;
  if (isCollapsed) {
    body = large ? (
      <p className={styles.note}>Large diff: {formatNumber(lineCount)} lines. Open it from the header to read them.</p>
    ) : null;
  } else if (binary) {
    body = (
      <p id={bodyId} className={styles.note}>
        Binary file: no lines to show.
      </p>
    );
  } else if (hunks.length === 0) {
    body = (
      <p id={bodyId} className={styles.note}>
        No changes to the file&apos;s lines.
      </p>
    );
  } else {
    body = (
      // Scrolls sideways inside itself, so it must be reachable by keyboard.
      // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
      <div id={bodyId} className={styles.wrap} role="region" aria-labelledby={captionId} tabIndex={0}>
        <table className={styles.table}>
          <caption>
            <VisuallyHidden id={captionId}>Changes to {path}</VisuallyHidden>
          </caption>
          <thead className={styles.columns}>
            <tr>
              <th scope="col">
                <VisuallyHidden>Old line</VisuallyHidden>
              </th>
              <th scope="col">
                <VisuallyHidden>New line</VisuallyHidden>
              </th>
              <th scope="col">
                <VisuallyHidden>Change</VisuallyHidden>
              </th>
              <th scope="col">
                <VisuallyHidden>Code</VisuallyHidden>
              </th>
            </tr>
          </thead>
          {hunks.map((hunk, h) => (
            <tbody key={h}>
              <tr className={styles.hunk}>
                <td colSpan={4}>{hunk.header}</td>
              </tr>
              {hunk.lines.map((line, l) =>
                line.kind === "note" ? (
                  <tr key={l} className={styles.noteRow}>
                    <td colSpan={4}>{line.text}</td>
                  </tr>
                ) : (
                  <tr key={l} className={styles.line} data-kind={line.kind}>
                    <td className={styles.num}>{line.oldNumber}</td>
                    <td className={styles.num}>{line.newNumber}</td>
                    <td className={styles.sign}>
                      <span aria-hidden="true">{signs[line.kind]}</span>
                      {signWords[line.kind] ? <VisuallyHidden>{signWords[line.kind]}</VisuallyHidden> : null}
                    </td>
                    <td className={styles.code}>{line.text}</td>
                  </tr>
                ),
              )}
            </tbody>
          ))}
        </table>
      </div>
    );
  }

  return (
    <section className={styles.diff} data-open={!isCollapsed} aria-labelledby={pathId}>
      <header className={styles.head}>
        <button
          type="button"
          className={styles.toggle}
          aria-expanded={!isCollapsed}
          aria-controls={isCollapsed ? undefined : bodyId}
          onClick={() => setCollapsed(!isCollapsed)}
        >
          <span className={styles.chevron}>
            <PixelIcon name="chevron-down" size="sm" color="inherit" />
          </span>
          <span id={pathId} className={styles.path}>
            {renamed ? (
              <>
                {oldPath} <span aria-hidden="true">→</span>
                <VisuallyHidden>renamed to</VisuallyHidden> {path}
              </>
            ) : (
              path
            )}
          </span>
        </button>
        <Pill tone={statusTone[status]}>{status}</Pill>
        {binary ? null : (
          <span className={styles.counts}>
            <span aria-hidden="true">
              +{formatNumber(added)} −{formatNumber(removed)}
            </span>
            <VisuallyHidden>
              {formatNumber(added)} added, {formatNumber(removed)} removed
            </VisuallyHidden>
          </span>
        )}
      </header>
      {body}
    </section>
  );
}
