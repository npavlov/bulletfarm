/*
 * Reads the parts of an architect's design.md that an approval depends on:
 * its summary, its open questions and its account of the current revision.
 * The design format names no sections, so headings are matched by their
 * usual wording; a design that uses other words still renders in full below.
 */

export interface DesignSection {
  /** The heading as plain text, without Markdown emphasis or code marks. */
  title: string;
  /** Number of `#`. */
  level: number;
  /** Everything under the heading up to the next heading of the same or a higher level. */
  body: string;
}

export interface DesignOpenQuestions {
  /** The section as written. */
  body: string;
  /** The opening sentence or paragraph of each question, Markdown. Empty when the design says there are none. */
  items: string[];
}

export interface DesignOutline {
  /** The design's own summary: what the change does. */
  summary?: string;
  openQuestions?: DesignOpenQuestions;
  /** The design's account of this revision ("## Revision 2"). */
  revision?: { number: number; body: string };
  /** The heading level of the design's sections, for a section appended after them. */
  sectionLevel: number;
}

const HEADING = /^ {0,3}(#{1,6})[ \t]+(.*?)[ \t]*#*[ \t]*$/;
const FENCE = /^ {0,3}(`{3,}|~{3,})/;
const ITEM = /^ {0,3}(?:\d{1,9}[.)]|[-*+])[ \t]+(.*)$/;
const ANY_ITEM = /^[ \t]*(?:\d{1,9}[.)]|[-*+])[ \t]+/;

const SUMMARY = /^(?:summary|overview|what changes|what this changes)\b/i;
const QUESTIONS = /^(?:(?:open|outstanding|unresolved)\s+questions|questions\s+for\b)/i;
const REVISION = /^(?:changes\s+in\s+|what\s+changed\s+in\s+)?revision\s+(\d+)\b/i;
const NONE = /^(?:\*\*|_)?(?:none|no\s+(?:open|outstanding|unresolved)?\s*questions?|nothing|n\/a)\b/i;

function plainHeading(text: string): string {
  return text.replace(/[`*_]/g, "").trim();
}

/** Lines outside fenced code: true where a line is code, so headings and items in code are skipped. */
function codeLines(lines: readonly string[]): boolean[] {
  const inCode: boolean[] = [];
  let fence = "";
  for (const line of lines) {
    const match = FENCE.exec(line);
    if (fence) {
      inCode.push(true);
      if (match && (match[1] ?? "")[0] === fence[0] && (match[1] ?? "").length >= fence.length && line.trim() === match[1]) fence = "";
    } else if (match) {
      inCode.push(true);
      fence = match[1] ?? "";
    } else {
      inCode.push(false);
    }
  }
  return inCode;
}

/** Every heading of the design with the text under it. */
export function designSections(source: string): DesignSection[] {
  const lines = source.replace(/\r\n?/g, "\n").split("\n");
  const code = codeLines(lines);
  const heads = lines.flatMap((line, index) => {
    const match = code[index] ? null : HEADING.exec(line);
    return match ? [{ index, level: (match[1] ?? "#").length, title: plainHeading(match[2] ?? "") }] : [];
  });
  return heads.map((head, i) => {
    const end = heads.slice(i + 1).find((next) => next.level <= head.level)?.index ?? lines.length;
    return { title: head.title, level: head.level, body: lines.slice(head.index + 1, end).join("\n").trim() };
  });
}

/** The opening paragraph of each top-level list item, or of each sub-heading, or of the text itself. */
function questionItems(body: string): string[] {
  const lines = body.split("\n");
  const code = codeLines(lines);
  const items: string[][] = [];
  let base = -1;
  let open = false;
  lines.forEach((line, index) => {
    if (code[index] || HEADING.test(line)) {
      open = false;
      return;
    }
    const item = ITEM.exec(line);
    const indent = /^ */.exec(line)?.[0].length ?? 0;
    if (item && (base < 0 || indent <= base)) {
      if (base < 0) base = indent;
      items.push([(item[1] ?? "").trim()]);
      open = true;
    } else if (line.trim() === "" || ANY_ITEM.test(line)) {
      open = false;
    } else if (open) {
      items[items.length - 1]?.push(line.trim());
    }
  });
  const found = items.map((item) => item.join(" ").trim()).filter((item) => item !== "");
  if (found.length > 0) return found;
  const headings = designSections(body).map((section) => section.title).filter(Boolean);
  if (headings.length > 0) return headings;
  const first = body.split(/\n[ \t]*\n/)[0]?.replace(/\s*\n\s*/g, " ").trim() ?? "";
  return first ? [first] : [];
}

function sectionLevel(sections: readonly DesignSection[]): number {
  if (sections.length === 0) return 2;
  const levels = sections.map((section) => section.level);
  const top = Math.min(...levels);
  const deeper = levels.filter((level) => level > top);
  const titles = levels.filter((level) => level === top).length;
  return titles === 1 && sections[0]?.level === top && deeper.length > 0 ? Math.min(...deeper) : top;
}

/** The summary, open questions and revision account of a design document (without its plan block). */
export function readDesign(document: string): DesignOutline {
  const sections = designSections(document);
  const summary = sections.find((section) => SUMMARY.test(section.title) && section.body !== "");
  const questions = sections.find((section) => QUESTIONS.test(section.title));
  const revisions = sections.flatMap((section) => {
    const match = REVISION.exec(section.title);
    return match ? [{ number: Number(match[1]), body: section.body }] : [];
  });
  const revision = revisions.sort((a, b) => b.number - a.number)[0];
  let openQuestions: DesignOpenQuestions | undefined;
  if (questions) {
    const body = questions.body;
    const first = body.replace(/^[ \t]*(?:\d{1,9}[.)]|[-*+])[ \t]+/, "");
    openQuestions = { body, items: body === "" || NONE.test(first) ? [] : questionItems(body) };
  }
  return {
    ...(summary ? { summary: summary.body } : {}),
    ...(openQuestions ? { openQuestions } : {}),
    ...(revision ? { revision } : {}),
    sectionLevel: sectionLevel(sections),
  };
}
