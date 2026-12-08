/*
 * A unified diff for one file, parsed into hunks of typed lines for Diff.tsx.
 * Header lines (diff --git, index, ---, +++, mode and rename lines) are
 * skipped; only what is inside @@ hunks is kept.
 */

export type DiffLineKind = "context" | "add" | "del" | "note";

export interface DiffLine {
  /** context: unchanged · add: added · del: removed · note: "\ No newline at end of file". */
  kind: DiffLineKind;
  /** The line without its leading sign. For a note, the note's words. */
  text: string;
  /** The line's number in the old file; absent on added lines and notes. */
  oldNumber?: number;
  /** The line's number in the new file; absent on removed lines and notes. */
  newNumber?: number;
}

export interface DiffHunk {
  /** The whole @@ line, as written. */
  header: string;
  oldStart: number;
  oldLines: number;
  newStart: number;
  newLines: number;
  /** The text after the closing @@: often the enclosing function. */
  section: string;
  lines: DiffLine[];
}

const HUNK = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)$/;

/** Parses a unified diff for one file into hunks with typed, numbered lines. */
export function parsePatch(patch: string): DiffHunk[] {
  const hunks: DiffHunk[] = [];
  const lines = patch.replace(/\r\n?/g, "\n").split("\n");
  if (lines[lines.length - 1] === "") lines.pop();

  let hunk: DiffHunk | null = null;
  let oldNumber = 0;
  let newNumber = 0;
  let oldLeft = 0;
  let newLeft = 0;

  for (const line of lines) {
    const head = HUNK.exec(line);
    if (head) {
      oldNumber = Number(head[1]);
      newNumber = Number(head[3]);
      oldLeft = head[2] === undefined ? 1 : Number(head[2]);
      newLeft = head[4] === undefined ? 1 : Number(head[4]);
      hunk = {
        header: line,
        oldStart: oldNumber,
        oldLines: oldLeft,
        newStart: newNumber,
        newLines: newLeft,
        section: (head[5] ?? "").trim(),
        lines: [],
      };
      hunks.push(hunk);
      continue;
    }
    if (!hunk) continue; // a header line before the first hunk

    if (line.startsWith("\\")) {
      hunk.lines.push({ kind: "note", text: line.slice(1).trim() });
      continue;
    }
    // Past the counts of the hunk header: a header line of something else, not content.
    if (oldLeft <= 0 && newLeft <= 0) continue;

    const sign = line[0];
    const text = line.slice(1);
    if (sign === "+") {
      hunk.lines.push({ kind: "add", text, newNumber });
      newNumber++;
      newLeft--;
    } else if (sign === "-") {
      hunk.lines.push({ kind: "del", text, oldNumber });
      oldNumber++;
      oldLeft--;
    } else {
      // A space, or an empty line where a tool trimmed the space of an empty context line.
      hunk.lines.push({ kind: "context", text: sign === " " ? text : line, oldNumber, newNumber });
      oldNumber++;
      newNumber++;
      oldLeft--;
      newLeft--;
    }
  }
  return hunks;
}

/** How many lines the hunks add and remove. */
export function countChanges(hunks: readonly DiffHunk[]): { added: number; removed: number } {
  let added = 0;
  let removed = 0;
  for (const hunk of hunks) {
    for (const line of hunk.lines) {
      if (line.kind === "add") added++;
      else if (line.kind === "del") removed++;
    }
  }
  return { added, removed };
}

/** Unchanged lines that a diff leaves out: before the first hunk, between hunks, and after the last. */
export interface DiffGap {
  /** 0 is before the first hunk; i is before hunk i; hunks.length is after the last hunk. */
  index: number;
  /** The first old line number in the gap. */
  oldFrom: number;
  /** The last old line number in the gap; undefined after the last hunk while the file's length is unknown. */
  oldTo?: number;
  /** Add to an old line number in the gap to get its new line number. */
  offset: number;
}

function oldBegin(hunk: DiffHunk): number {
  return hunk.oldLines > 0 ? hunk.oldStart : hunk.oldStart + 1;
}

function oldEnd(hunk: DiffHunk): number {
  return hunk.oldLines > 0 ? hunk.oldStart + hunk.oldLines : hunk.oldStart + 1;
}

function newBegin(hunk: DiffHunk): number {
  return hunk.newLines > 0 ? hunk.newStart : hunk.newStart + 1;
}

function newEnd(hunk: DiffHunk): number {
  return hunk.newLines > 0 ? hunk.newStart + hunk.newLines : hunk.newStart + 1;
}

/**
 * The gaps of unchanged lines around the hunks. `oldTotal` is the old file's
 * length when known (from a full-context patch); without it the gap after the
 * last hunk has no end. Empty gaps are left out, and an added or deleted file
 * has none.
 */
export function findGaps(hunks: readonly DiffHunk[], oldTotal?: number): DiffGap[] {
  const gaps: DiffGap[] = [];
  const last = hunks[hunks.length - 1];
  // A start of 0 means an empty side: an added or deleted file has nothing unchanged.
  if (!last || last.oldStart === 0 || last.newStart === 0) return gaps;
  hunks.forEach((hunk, i) => {
    const previous = hunks[i - 1];
    const oldFrom = previous ? oldEnd(previous) : 1;
    const oldTo = oldBegin(hunk) - 1;
    if (oldTo >= oldFrom) gaps.push({ index: i, oldFrom, oldTo, offset: newBegin(hunk) - oldBegin(hunk) });
  });
  const oldFrom = oldEnd(last);
  const offset = newEnd(last) - oldEnd(last);
  if (oldTotal === undefined) gaps.push({ index: hunks.length, oldFrom, offset });
  else if (oldTotal >= oldFrom) gaps.push({ index: hunks.length, oldFrom, oldTo: oldTotal, offset });
  return gaps;
}

/** The old file's unchanged lines by number, and its length, read from a patch with full context. */
export function unchangedLines(fullPatch: string): { lines: Map<number, string>; oldTotal: number } {
  const lines = new Map<number, string>();
  let oldTotal = 0;
  for (const hunk of parsePatch(fullPatch)) {
    for (const line of hunk.lines) {
      if (line.oldNumber === undefined) continue;
      oldTotal = Math.max(oldTotal, line.oldNumber);
      if (line.kind === "context") lines.set(line.oldNumber, line.text);
    }
  }
  return { lines, oldTotal };
}
