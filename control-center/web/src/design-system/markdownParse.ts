/*
 * A small Markdown parser for specs and the plans written into them: a subset
 * of CommonMark and GitHub Flavored Markdown, turned into a tree that
 * Markdown.tsx renders as React elements. It never produces HTML, so raw HTML
 * in the source stays text.
 *
 * Blocks: ATX headings, paragraphs, fenced code, block quotes, bullet and
 * ordered lists (nested by indentation), task list items, pipe tables and
 * horizontal rules. Inline: code spans, strong, emphasis, links and backslash
 * escapes. Not supported: setext headings, indented code, reference links,
 * images, autolinks and HTML.
 */

export type Inline =
  | { type: "text"; text: string }
  | { type: "code"; text: string }
  | { type: "strong"; children: Inline[] }
  | { type: "em"; children: Inline[] }
  /** Only safe destinations become links; see `safeHref`. */
  | { type: "link"; href: string; external: boolean; children: Inline[] };

export type TableAlign = "left" | "center" | "right" | null;

export type HeadingLevel = 1 | 2 | 3 | 4 | 5 | 6;

export interface ListItem {
  /** A task list item: `- [x]` is "done", `- [ ]` is "open". */
  task: "done" | "open" | null;
  children: Block[];
}

export type Block =
  | { type: "heading"; level: HeadingLevel; children: Inline[] }
  | { type: "paragraph"; children: Inline[] }
  | { type: "code"; lang: string; text: string }
  | { type: "quote"; children: Block[] }
  | { type: "list"; ordered: boolean; start: number; tight: boolean; items: ListItem[] }
  | { type: "table"; align: TableAlign[]; head: Inline[][]; rows: Inline[][][] }
  | { type: "rule" };

/** Parses Markdown source into blocks. */
export function parseMarkdown(source: string): Block[] {
  const lines = source.replace(/\r\n?/g, "\n").split("\n").map(expandTabs);
  return parseBlocks(lines);
}

/* ── Blocks ─────────────────────────────────────────────────────────────── */

const HEADING = /^ {0,3}(#{1,6})(?:[ \t]+(.*?))?[ \t]*$/;
const RULE = /^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$/;
const QUOTE = /^ {0,3}> ?(.*)$/;
const ITEM = /^( *)([-*+]|\d{1,9}[.)])(?:( +)(.*))?$/;
const TASK = /^\[([ xX])\](?:[ \t]+|$)/;
const DELIMITER_CELL = /^:?-+:?$/;

interface Fence {
  indent: number;
  marker: string;
  lang: string;
}

interface ItemStart {
  indent: number;
  ordered: boolean;
  number: number;
  /** Where the item's content starts: lines indented this far belong to it. */
  contentIndent: number;
  text: string;
}

function expandTabs(line: string): string {
  const lead = /^[ \t]+/.exec(line)?.[0];
  if (!lead || !lead.includes("\t")) return line;
  let column = 0;
  let out = "";
  for (const ch of lead) {
    const width = ch === "\t" ? 4 - (column % 4) : 1;
    out += " ".repeat(width);
    column += width;
  }
  return out + line.slice(lead.length);
}

function isBlank(line: string): boolean {
  return line.trim() === "";
}

function indentOf(line: string): number {
  return /^ */.exec(line)?.[0].length ?? 0;
}

function matchFence(line: string): Fence | null {
  const m = /^( {0,3})(`{3,}|~{3,})(.*)$/.exec(line);
  if (!m) return null;
  const marker = m[2] ?? "";
  const info = m[3] ?? "";
  // A backtick fence's info string cannot hold a backtick: that is inline code.
  if (marker.startsWith("`") && info.includes("`")) return null;
  return { indent: (m[1] ?? "").length, marker, lang: info.trim().split(/\s+/)[0] ?? "" };
}

function matchItem(line: string): ItemStart | null {
  if (RULE.test(line)) return null;
  const m = ITEM.exec(line);
  if (!m) return null;
  const indent = (m[1] ?? "").length;
  const marker = m[2] ?? "";
  const spaces = (m[3] ?? "").length;
  const text = m[4] ?? "";
  const ordered = /\d/.test(marker);
  // Five or more spaces after the marker would be indented code: count one.
  const gap = text === "" || spaces > 4 ? 1 : spaces;
  return {
    indent,
    ordered,
    number: ordered ? parseInt(marker, 10) : 1,
    contentIndent: indent + marker.length + gap,
    text: spaces > 4 ? " ".repeat(spaces - 1) + text : text,
  };
}

/** A line that ends a paragraph instead of continuing it. */
function interruptsParagraph(line: string): boolean {
  if (matchFence(line) || HEADING.test(line) || RULE.test(line) || QUOTE.test(line)) return true;
  const item = matchItem(line);
  // As in CommonMark: only an ordered list starting at 1, and never an empty item, interrupts a paragraph.
  return item !== null && item.text.trim() !== "" && (!item.ordered || item.number === 1);
}

function splitRow(line: string): string[] {
  let s = line.trim();
  if (s.startsWith("|")) s = s.slice(1);
  if (s.endsWith("|") && !s.endsWith("\\|")) s = s.slice(0, -1);
  const cells: string[] = [];
  let cell = "";
  for (let k = 0; k < s.length; k++) {
    const ch = s[k];
    if (ch === "\\" && s[k + 1] === "|") {
      cell += "|";
      k++;
    } else if (ch === "|") {
      cells.push(cell.trim());
      cell = "";
    } else {
      cell += ch;
    }
  }
  cells.push(cell.trim());
  return cells;
}

function tableAlign(lines: string[], i: number): TableAlign[] | null {
  const head = lines[i];
  const delimiter = lines[i + 1];
  if (head === undefined || delimiter === undefined || !head.includes("|") || !delimiter.includes("|")) return null;
  const cells = splitRow(delimiter);
  if (!cells.every((c) => DELIMITER_CELL.test(c))) return null;
  if (splitRow(head).length !== cells.length) return null;
  return cells.map((c) => {
    const left = c.startsWith(":");
    const right = c.endsWith(":");
    return left && right ? "center" : right ? "right" : left ? "left" : null;
  });
}

function parseBlocks(lines: string[]): Block[] {
  const blocks: Block[] = [];
  let i = 0;
  while (i < lines.length) {
    const line = lines[i] ?? "";
    if (isBlank(line)) {
      i++;
      continue;
    }

    const fence = matchFence(line);
    if (fence) {
      const close = new RegExp(`^ {0,3}${fence.marker[0] === "`" ? "`" : "~"}{${fence.marker.length},}[ \\t]*$`);
      const body: string[] = [];
      i++;
      while (i < lines.length && !close.test(lines[i] ?? "")) {
        const l = lines[i] ?? "";
        body.push(l.slice(Math.min(fence.indent, indentOf(l))));
        i++;
      }
      i++; // the closing fence; an unclosed fence runs to the end
      blocks.push({ type: "code", lang: fence.lang, text: body.join("\n") });
      continue;
    }

    const heading = HEADING.exec(line);
    if (heading) {
      let text = heading[2] ?? "";
      text = /^#+$/.test(text) ? "" : text.replace(/[ \t]+#+$/, "");
      const level = (heading[1] ?? "#").length as HeadingLevel;
      blocks.push({ type: "heading", level, children: parseInline(text.trim()) });
      i++;
      continue;
    }

    if (RULE.test(line)) {
      blocks.push({ type: "rule" });
      i++;
      continue;
    }

    if (QUOTE.test(line)) {
      const inner: string[] = [];
      let lazy = false;
      while (i < lines.length) {
        const l = lines[i] ?? "";
        const m = QUOTE.exec(l);
        if (m) {
          const content = m[1] ?? "";
          inner.push(content);
          lazy = !isBlank(content) && !matchFence(content) && !HEADING.test(content) && !RULE.test(content);
        } else if (lazy && !isBlank(l) && !interruptsParagraph(l)) {
          inner.push(l);
        } else {
          break;
        }
        i++;
      }
      blocks.push({ type: "quote", children: parseBlocks(inner) });
      continue;
    }

    if (matchItem(line)) {
      const [list, next] = parseList(lines, i);
      blocks.push(list);
      i = next;
      continue;
    }

    const align = tableAlign(lines, i);
    if (align) {
      const width = align.length;
      const fit = (cells: string[]) =>
        Array.from({ length: width }, (_, k) => parseInline(cells[k] ?? ""));
      const head = fit(splitRow(line));
      const rows: Inline[][][] = [];
      i += 2;
      while (i < lines.length && !isBlank(lines[i] ?? "") && !interruptsParagraph(lines[i] ?? "")) {
        rows.push(fit(splitRow(lines[i] ?? "")));
        i++;
      }
      blocks.push({ type: "table", align, head, rows });
      continue;
    }

    // A paragraph: its soft line breaks are joined with a space.
    const text: string[] = [line.trim()];
    i++;
    while (
      i < lines.length &&
      !isBlank(lines[i] ?? "") &&
      !interruptsParagraph(lines[i] ?? "") &&
      !tableAlign(lines, i)
    ) {
      text.push((lines[i] ?? "").trim());
      i++;
    }
    blocks.push({ type: "paragraph", children: parseInline(text.join(" ")) });
  }
  return blocks;
}

function parseList(lines: string[], start: number): [Block, number] {
  const first = matchItem(lines[start] ?? "") as ItemStart;
  const items: ListItem[] = [];
  let tight = true;
  let i = start;

  while (i < lines.length) {
    const item = matchItem(lines[i] ?? "");
    if (!item || item.ordered !== first.ordered) break;

    const content: string[] = [item.text];
    let blank = false;
    let blankInside = false;
    let lazy = !isBlank(item.text);
    let j = i + 1;
    while (j < lines.length) {
      const l = lines[j] ?? "";
      if (isBlank(l)) {
        content.push("");
        blank = true;
        j++;
        continue;
      }
      const indent = indentOf(l);
      const sub = indent < item.contentIndent ? matchItem(l) : null;
      if (indent >= item.contentIndent || (sub && sub.indent > item.indent)) {
        // Indented under this item, or a list item indented further than this one: it nests.
        if (blank) blankInside = true;
        const rest = l.slice(Math.min(indent, item.contentIndent));
        content.push(rest);
        lazy = !matchFence(rest) && !HEADING.test(rest) && !RULE.test(rest);
      } else if (!sub && !blank && lazy && !interruptsParagraph(l)) {
        // A lazy continuation of the item's paragraph.
        content.push(l.trim());
      } else {
        break;
      }
      blank = false;
      j++;
    }

    while (content.length > 0 && isBlank(content[content.length - 1] ?? "x")) content.pop();
    if (blankInside) tight = false;
    if (blank && j < lines.length) {
      const next = matchItem(lines[j] ?? "");
      if (next && next.ordered === first.ordered) tight = false;
    }

    let task: ListItem["task"] = null;
    const taskMatch = TASK.exec(content[0] ?? "");
    if (taskMatch) {
      task = taskMatch[1] === " " ? "open" : "done";
      content[0] = (content[0] ?? "").slice(taskMatch[0].length);
    }
    items.push({ task, children: parseBlocks(content) });
    i = j;
  }

  return [{ type: "list", ordered: first.ordered, start: first.number, tight, items }, i];
}

/* ── Inline ─────────────────────────────────────────────────────────────── */

const PUNCTUATION = /[!-/:-@[-`{-~]/;
const WORD = /[\p{L}\p{N}]/u;
const SPACE = /\s/;

function runLength(s: string, at: number, ch: string): number {
  let n = 0;
  while (s[at + n] === ch) n++;
  return n;
}

/** Where a code span opened by `run` backticks closes, or -1. */
function codeClose(s: string, from: number, run: number): number {
  let k = from;
  while (k < s.length) {
    if (s[k] === "`") {
      const r = runLength(s, k, "`");
      if (r === run) return k;
      k += r;
    } else {
      k++;
    }
  }
  return -1;
}

interface LinkMatch {
  text: string;
  destination: string;
  end: number;
}

function matchLink(s: string, at: number): LinkMatch | null {
  let depth = 0;
  let k = at;
  for (; k < s.length; k++) {
    const ch = s[k];
    if (ch === "\\") {
      k++;
    } else if (ch === "`") {
      const r = runLength(s, k, "`");
      const close = codeClose(s, k + r, r);
      k = (close >= 0 ? close + r : k + r) - 1;
    } else if (ch === "[") {
      depth++;
    } else if (ch === "]") {
      depth--;
      if (depth === 0) break;
    }
  }
  if (k >= s.length || s[k + 1] !== "(") return null;
  const textEnd = k;
  let p = k + 2;
  while (s[p] === " " || s[p] === "\t") p++;

  let destination = "";
  if (s[p] === "<") {
    const close = s.indexOf(">", p + 1);
    if (close < 0) return null;
    destination = s.slice(p + 1, close);
    if (destination.includes("<")) return null;
    p = close + 1;
  } else {
    let parens = 0;
    while (p < s.length) {
      const ch = s[p] ?? "";
      if (ch === "\\" && PUNCTUATION.test(s[p + 1] ?? "")) {
        destination += s[p + 1];
        p += 2;
        continue;
      }
      if (SPACE.test(ch)) break;
      if (ch === "(") parens++;
      if (ch === ")") {
        if (parens === 0) break;
        parens--;
      }
      destination += ch;
      p++;
    }
  }

  while (s[p] === " " || s[p] === "\t") p++;
  const open = s[p];
  if (open === '"' || open === "'" || open === "(") {
    const closer = open === "(" ? ")" : open;
    p++;
    while (p < s.length && s[p] !== closer) p += s[p] === "\\" ? 2 : 1;
    if (p >= s.length) return null;
    p++;
    while (s[p] === " " || s[p] === "\t") p++;
  }
  if (s[p] !== ")") return null;
  return { text: s.slice(at + 1, textEnd), destination, end: p + 1 };
}

/**
 * The link's destination if it is safe to follow, otherwise null: http:,
 * https: and mailto: links, # anchors and relative paths. Anything else
 * (javascript:, data:, vbscript:, file:) is refused. Control characters and
 * spaces are dropped before the scheme is read, as a browser would.
 */
export function safeHref(raw: string): string | null {
  const href = raw.trim();
  if (href === "") return null;
  // eslint-disable-next-line no-control-regex
  const squashed = href.replace(/[\u0000- \u007f-\u009f]/g, "");
  const scheme = /^([a-z][a-z0-9+.-]*):/i.exec(squashed);
  if (scheme) return ["http", "https", "mailto"].includes((scheme[1] ?? "").toLowerCase()) ? href : null;
  // No scheme: an anchor or a relative path. A colon before any / ? # would read as one.
  if (/^[^/?#]*:/.test(squashed)) return null;
  return href;
}

function emphasisClose(s: string, from: number, ch: string, length: number): number {
  let k = from;
  while (k < s.length) {
    const c = s[k];
    if (c === "\\") {
      k += 2;
    } else if (c === "`") {
      const r = runLength(s, k, "`");
      const close = codeClose(s, k + r, r);
      k = close >= 0 ? close + r : k + r;
    } else if (c === "[") {
      const link = matchLink(s, k);
      k = link ? link.end : k + 1;
    } else if (c === ch) {
      const r = runLength(s, k, ch);
      const closes =
        r === length && k > from && !SPACE.test(s[k - 1] ?? "") && !(ch === "_" && WORD.test(s[k + r] ?? ""));
      if (closes) return k;
      k += r;
    } else {
      k++;
    }
  }
  return -1;
}

function matchEmphasis(s: string, at: number, inLink: boolean): { node: Inline; end: number } | null {
  const ch = s[at] ?? "";
  const run = runLength(s, at, ch);
  const after = s[at + run];
  if (after === undefined || SPACE.test(after)) return null;
  // An underscore inside a word (snake_case) is not emphasis.
  if (ch === "_" && WORD.test(s[at - 1] ?? "")) return null;
  for (let length = Math.min(run, 3); length >= 1; length--) {
    const close = emphasisClose(s, at + length, ch, length);
    if (close < 0) continue;
    const children = parseInline(s.slice(at + length, close), inLink);
    const node: Inline =
      length === 3
        ? { type: "strong", children: [{ type: "em", children }] }
        : length === 2
          ? { type: "strong", children }
          : { type: "em", children };
    return { node, end: close + length };
  }
  return null;
}

function mergeText(nodes: Inline[]): Inline[] {
  const out: Inline[] = [];
  for (const node of nodes) {
    const last = out[out.length - 1];
    if (node.type === "text" && last?.type === "text") {
      out[out.length - 1] = { type: "text", text: last.text + node.text };
    } else if (node.type !== "text" || node.text !== "") {
      out.push(node);
    }
  }
  return out;
}

/** Parses the inline content of one block. Inside a link's text, no further links are made. */
export function parseInline(s: string, inLink = false): Inline[] {
  const out: Inline[] = [];
  let text = "";
  const flush = () => {
    if (text) out.push({ type: "text", text });
    text = "";
  };

  let i = 0;
  while (i < s.length) {
    const ch = s[i] ?? "";

    if (ch === "\\" && PUNCTUATION.test(s[i + 1] ?? "")) {
      text += s[i + 1];
      i += 2;
      continue;
    }

    if (ch === "`") {
      const run = runLength(s, i, "`");
      const close = codeClose(s, i + run, run);
      if (close >= 0) {
        flush();
        let code = s.slice(i + run, close);
        if (code.length >= 2 && code.startsWith(" ") && code.endsWith(" ") && code.trim() !== "") {
          code = code.slice(1, -1);
        }
        out.push({ type: "code", text: code });
        i = close + run;
      } else {
        text += s.slice(i, i + run);
        i += run;
      }
      continue;
    }

    if (ch === "[" && !inLink) {
      const link = matchLink(s, i);
      if (link) {
        flush();
        const children = parseInline(link.text, true);
        const href = safeHref(link.destination);
        if (href) out.push({ type: "link", href, external: /^(?:https?:)?\/\//i.test(href), children });
        else out.push(...children); // an unsafe destination: the link text only, as plain text
        i = link.end;
        continue;
      }
    }

    if (ch === "*" || ch === "_") {
      const emphasis = matchEmphasis(s, i, inLink);
      if (emphasis) {
        flush();
        out.push(emphasis.node);
        i = emphasis.end;
      } else {
        const run = runLength(s, i, ch);
        text += s.slice(i, i + run);
        i += run;
      }
      continue;
    }

    text += ch;
    i++;
  }
  flush();
  return mergeText(out);
}

/** The text of inline content without its formatting: for labels. */
export function plainText(nodes: readonly Inline[]): string {
  return nodes.map((node) => (node.type === "text" || node.type === "code" ? node.text : plainText(node.children))).join("");
}

/** A heading of the document itself (not one inside a list or quote), with its anchor. */
export interface OutlineHeading {
  block: Extract<Block, { type: "heading" }>;
  level: HeadingLevel;
  /** The heading as plain text. */
  text: string;
  /** A unique element id: the prefix, then the text as a slug. */
  id: string;
}

/** The document's own headings in order, each with a unique anchor id under `prefix`. */
export function outlineOf(blocks: readonly Block[], prefix: string): OutlineHeading[] {
  const seen = new Map<string, number>();
  return blocks.flatMap((block) => {
    if (block.type !== "heading") return [];
    const text = plainText(block.children).trim();
    const slug = text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") || "section";
    const count = (seen.get(slug) ?? 0) + 1;
    seen.set(slug, count);
    return [{ block, level: block.level, text, id: `${prefix}-${slug}${count === 1 ? "" : `-${count}`}` }];
  });
}
