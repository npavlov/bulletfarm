import {
  forwardRef,
  useEffect,
  useId,
  useImperativeHandle,
  useMemo,
  useRef,
  useState,
  type MouseEvent,
  type ReactNode,
} from "react";
import { Button } from "./Button";
import styles from "./Diff.module.css";
import { countChanges, findGaps, parsePatch, unchangedLines, type DiffGap, type DiffLine } from "./diffParse";
import { formatNumber, useControllable } from "./internal";
import { LoaderDots } from "./Loader";
import { Pill } from "./Pill";
import { PixelIcon } from "./PixelIcon";
import type { StateTone } from "./types";
import { VisuallyHidden } from "./VisuallyHidden";

export type DiffStatus = "added" | "modified" | "deleted" | "renamed";

/** Where a changed file stands: on the run branch, tracked but not committed, or new and not added. */
export type DiffScope = "committed" | "uncommitted" | "untracked";

/** A side of the diff and a line number on it. */
export interface DiffLineRef {
  side: "old" | "new";
  number: number;
}

/** Lines to highlight and bring into view: one line, or `from` to `to` on one side. */
export interface DiffTarget {
  side: "old" | "new";
  from: number;
  to?: number;
}

/** Moves between the hunks ("changes") of a Diff, for keyboard shortcuts such as n and p. */
export interface DiffHandle {
  /** How many changes the diff has. */
  readonly changeCount: number;
  /** Opens the diff if collapsed and brings change `index` (from 0) into view. False when there is no such change. */
  showChange(index: number): boolean;
}

/** How many unchanged lines one press of Expand up or Expand down reveals. */
const expandStep = 20;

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
  /** Counts from the server, when the patch is cut short. Default: counted from the patch. */
  counts?: { added: number; removed: number };
  /** Shown as a word after the counts. */
  scope?: DiffScope;
  /** Controls at the end of the header: copy, wrap, viewed. */
  actions?: ReactNode;
  /** Wrap long lines instead of scrolling sideways. */
  wrap?: boolean;
  /** Lines to highlight with `--bf-diff-target` and an accent edge, and scroll into view. */
  targetLines?: DiffTarget;
  /** Makes the line numbers pointer targets: a click reports the line, Shift extends a range. */
  onLineSelect?: (line: DiffLineRef, extend: boolean) => void;
  /**
   * The same file's patch with every unchanged line (git diff -U for the whole
   * file). With it, gaps between hunks expand from it locally.
   */
  contextPatch?: string;
  /** Asked for the first time a gap is expanded and `contextPatch` is missing. */
  onRequestContext?: () => void;
  /** `contextPatch` is being read. */
  contextLoading?: boolean;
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

interface Expansion {
  /** Lines revealed from the top of the gap, under the change before it. */
  top: number;
  /** Lines revealed from the bottom of the gap, above the change after it. */
  bottom: number;
}

function inTarget(line: DiffLine, target: DiffTarget | undefined): boolean {
  if (!target) return false;
  const number = target.side === "new" ? line.newNumber : line.oldNumber;
  if (number === undefined) return false;
  const to = target.to ?? target.from;
  return number >= Math.min(target.from, to) && number <= Math.max(target.from, to);
}

/** One file's changes: a header with the path, status and counts, and its lines in a table that scrolls sideways inside itself. */
export const Diff = forwardRef<DiffHandle, DiffProps>(function Diff(
  {
    path,
    oldPath,
    patch,
    status = "modified",
    binary = false,
    counts,
    scope,
    actions,
    wrap = false,
    targetLines,
    onLineSelect,
    contextPatch,
    onRequestContext,
    contextLoading = false,
    collapsed,
    defaultCollapsed,
    onCollapsedChange,
    collapseAbove = 400,
  },
  ref,
) {
  const id = useId();
  const hunks = useMemo(() => (binary ? [] : parsePatch(patch)), [binary, patch]);
  const counted = useMemo(() => countChanges(hunks), [hunks]);
  const { added, removed } = counts ?? counted;
  const lineCount = hunks.reduce((sum, hunk) => sum + hunk.lines.length, 0);
  const large = lineCount > collapseAbove;
  const [isCollapsed, setCollapsed] = useControllable(collapsed, defaultCollapsed ?? large, onCollapsedChange);
  const full = useMemo(() => (contextPatch === undefined ? undefined : unchangedLines(contextPatch)), [contextPatch]);
  const gaps = useMemo(() => {
    const byIndex = new Map<number, DiffGap>();
    if (!onRequestContext && !full) return byIndex;
    for (const gap of findGaps(hunks, full?.oldTotal)) byIndex.set(gap.index, gap);
    return byIndex;
  }, [hunks, full, onRequestContext]);
  const [expanded, setExpanded] = useState<Record<number, Expansion>>({});
  const hunkRefs = useRef<(HTMLTableCellElement | null)[]>([]);
  const firstTarget = useRef<HTMLTableRowElement | null>(null);

  // A new patch is a new file or a new version of it: forget what was expanded.
  useEffect(() => setExpanded({}), [patch]);

  useImperativeHandle(
    ref,
    () => ({
      changeCount: hunks.length,
      showChange(index: number) {
        if (index < 0 || index >= hunks.length) return false;
        if (isCollapsed) setCollapsed(false);
        // After an open, the rows exist on the next frame.
        const go = () => {
          const cell = hunkRefs.current[index];
          cell?.scrollIntoView?.({ block: "start" });
          cell?.focus({ preventScroll: true });
        };
        if (isCollapsed) requestAnimationFrame(go);
        else go();
        return true;
      },
    }),
    [hunks.length, isCollapsed, setCollapsed],
  );

  const targetKey = targetLines ? `${targetLines.side}${targetLines.from}-${targetLines.to ?? ""}` : "";
  useEffect(() => {
    if (targetKey) firstTarget.current?.scrollIntoView?.({ block: "center" });
  }, [targetKey, hunks, isCollapsed]);

  const renamed = status === "renamed" && oldPath && oldPath !== path;
  const pathId = `${id}-path`;
  const bodyId = `${id}-body`;
  const captionId = `${id}-caption`;

  function expand(gap: DiffGap, how: "up" | "down" | "all") {
    setExpanded((current) => {
      const now = current[gap.index] ?? { top: 0, bottom: 0 };
      const next =
        how === "all"
          ? { top: Number.MAX_SAFE_INTEGER, bottom: now.bottom }
          : how === "down"
            ? { ...now, top: now.top + expandStep }
            : { ...now, bottom: now.bottom + expandStep };
      return { ...current, [gap.index]: next };
    });
    if (!full) onRequestContext?.();
  }

  let targetSeen = false;
  function lineRow(line: DiffLine, key: string, revealed = false) {
    const target = inTarget(line, targetLines);
    const first = target && !targetSeen;
    if (target) targetSeen = true;
    const number = (side: "old" | "new", value: number | undefined) => {
      if (value === undefined || !onLineSelect) return value;
      return (
        <button
          type="button"
          tabIndex={-1}
          className={styles.numButton}
          aria-label={`${side === "new" ? "New" : "Old"} line ${value}`}
          onClick={(event: MouseEvent) => onLineSelect({ side, number: value }, event.shiftKey)}
        >
          {value}
        </button>
      );
    };
    return (
      <tr
        key={key}
        ref={first ? firstTarget : undefined}
        className={styles.line}
        data-kind={line.kind}
        data-target={target || undefined}
        data-revealed={revealed || undefined}
      >
        <td className={styles.num}>{number("old", line.oldNumber)}</td>
        <td className={styles.num}>{number("new", line.newNumber)}</td>
        <td className={styles.sign}>
          <span aria-hidden="true">{signs[line.kind]}</span>
          {signWords[line.kind] ? <VisuallyHidden>{signWords[line.kind]}</VisuallyHidden> : null}
          {target ? <VisuallyHidden>linked line</VisuallyHidden> : null}
        </td>
        <td className={styles.code}>{line.text}</td>
      </tr>
    );
  }

  /** The revealed lines above the gap row, the gap row, and the revealed lines below it. */
  function gapRows(gap: DiffGap | undefined) {
    if (!gap) return { above: null, row: null, below: null };
    const known = gap.oldTo !== undefined;
    const size = known ? (gap.oldTo as number) - gap.oldFrom + 1 : undefined;
    const state = expanded[gap.index] ?? { top: 0, bottom: 0 };
    const reveal = (from: number, to: number) => {
      const rows = [];
      for (let n = from; n <= to; n++) {
        const text = full?.lines.get(n);
        if (text === undefined) continue;
        rows.push(lineRow({ kind: "context", text, oldNumber: n, newNumber: n + gap.offset }, `g${gap.index}-${n}`, true));
      }
      return rows;
    };
    let top = 0;
    let bottom = 0;
    if (full && size !== undefined) {
      top = Math.min(state.top, size);
      bottom = Math.min(state.bottom, size - top);
    }
    const left = size === undefined ? undefined : size - top - bottom;
    const above = top > 0 ? reveal(gap.oldFrom, gap.oldFrom + top - 1) : null;
    const below = bottom > 0 && size !== undefined ? reveal(gap.oldFrom + size - bottom, gap.oldFrom + size - 1) : null;
    if (left === 0) return { above, row: null, below };
    const first = gap.index === 0;
    const last = gap.index === hunks.length;
    const canExpand = Boolean(full || onRequestContext);
    const words = left === undefined ? "Unchanged lines below" : `${formatNumber(left)} unchanged ${left === 1 ? "line" : "lines"}`;
    const row = (
      <tr className={styles.gap}>
        <td colSpan={4}>
          <span className={styles.gapInner}>
            <span className={styles.gapWords}>
              <span aria-hidden="true">··· </span>
              {words}
            </span>
            {canExpand ? (
              <>
                {!first && (left === undefined || left > expandStep) ? (
                  <Button size="sm" tone="ghost" onClick={() => expand(gap, "down")}>
                    Expand down
                  </Button>
                ) : null}
                {!last && left !== undefined && left > expandStep ? (
                  <Button size="sm" tone="ghost" onClick={() => expand(gap, "up")}>
                    Expand up
                  </Button>
                ) : null}
                <Button size="sm" tone="ghost" onClick={() => expand(gap, "all")}>
                  {left === undefined ? "Expand all" : `Expand all ${formatNumber(left)}`}
                </Button>
                {contextLoading ? (
                  <span role="status">
                    <LoaderDots />
                    <VisuallyHidden>Reading unchanged lines</VisuallyHidden>
                  </span>
                ) : null}
              </>
            ) : null}
          </span>
        </td>
      </tr>
    );
    return { above, row, below };
  }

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
    const trailing = gapRows(gaps.get(hunks.length));
    body = (
      // Scrolls sideways inside itself, so it must be reachable by keyboard.
      // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
      <div id={bodyId} className={styles.wrap} role="region" aria-labelledby={captionId} tabIndex={0}>
        <table className={styles.table} data-wrap={wrap || undefined}>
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
          {hunks.map((hunk, h) => {
            const gap = gapRows(gaps.get(h));
            return (
              <tbody key={h}>
                {gap.above}
                {gap.row}
                <tr className={styles.hunk}>
                  <td
                    colSpan={4}
                    tabIndex={-1}
                    ref={(el) => {
                      hunkRefs.current[h] = el;
                    }}
                  >
                    <VisuallyHidden>{`Change ${h + 1} of ${hunks.length}: `}</VisuallyHidden>
                    {hunk.header}
                  </td>
                </tr>
                {gap.below}
                {hunk.lines.map((line, l) =>
                  line.kind === "note" ? (
                    <tr key={l} className={styles.noteRow}>
                      <td colSpan={4}>{line.text}</td>
                    </tr>
                  ) : (
                    lineRow(line, String(l))
                  ),
                )}
              </tbody>
            );
          })}
          {trailing.above || trailing.row ? (
            <tbody>
              {trailing.above}
              {trailing.row}
            </tbody>
          ) : null}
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
        {scope ? <span className={styles.scope}>{scope}</span> : null}
        {actions ? <div className={styles.actions}>{actions}</div> : null}
      </header>
      {body}
    </section>
  );
});
