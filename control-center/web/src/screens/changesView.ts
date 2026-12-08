/*
 * The changed files tab without React: its URL, its filters, and the viewed
 * marks kept per device. RunChanges.tsx draws these.
 */
import type { components } from "../api/schema";
import type { DiffTarget } from "../design-system";

export type Change = components["schemas"]["RunChange"];
export type Changes = components["schemas"]["RunChanges"];

export type StatusFilter = "any" | "added" | "modified" | "deleted" | "renamed" | "binary" | "uncommitted";

export const statusFilters: { value: StatusFilter; label: string }[] = [
  { value: "any", label: "Any status" },
  { value: "added", label: "Added" },
  { value: "modified", label: "Modified" },
  { value: "deleted", label: "Deleted" },
  { value: "renamed", label: "Renamed" },
  { value: "binary", label: "Binary" },
  { value: "uncommitted", label: "Not committed" },
];

/** What the hash query of #/runs/<id>/changes carries. Filters are not stored anywhere else. */
export interface ChangesQuery {
  file?: string;
  line?: DiffTarget;
  q: string;
  status: StatusFilter;
  hideViewed: boolean;
}

/** "R42" or "L7-L9": R is the new side, L the old side. */
export function parseLine(value: string | null): DiffTarget | undefined {
  const match = /^([LR])(\d+)(?:-[LR]?(\d+))?$/.exec(value ?? "");
  if (!match) return undefined;
  const from = Number(match[2]);
  const to = match[3] ? Number(match[3]) : undefined;
  return { side: match[1] === "L" ? "old" : "new", from, to: to === undefined || to === from ? undefined : to };
}

export function formatLine(target: DiffTarget): string {
  const side = target.side === "old" ? "L" : "R";
  return target.to === undefined || target.to === target.from ? `${side}${target.from}` : `${side}${target.from}-${side}${target.to}`;
}

/** Reads the query after the route in a hash such as #/runs/x/changes?file=a.go&line=R4. */
export function parseChangesQuery(hash: string): ChangesQuery {
  const index = hash.indexOf("?");
  const params = new URLSearchParams(index < 0 ? "" : hash.slice(index + 1));
  const status = params.get("status") as StatusFilter | null;
  return {
    file: params.get("file") || undefined,
    line: parseLine(params.get("line")),
    q: params.get("q") ?? "",
    status: status && statusFilters.some((option) => option.value === status) ? status : "any",
    hideViewed: params.get("viewed") === "hide",
  };
}

/** The hash for this tab with a query; empty values are left out. */
export function changesHash(run: string, query: ChangesQuery): string {
  const params = new URLSearchParams();
  if (query.file) params.set("file", query.file);
  if (query.file && query.line) params.set("line", formatLine(query.line));
  if (query.q) params.set("q", query.q);
  if (query.status !== "any") params.set("status", query.status);
  if (query.hideViewed) params.set("viewed", "hide");
  const search = params.toString();
  return `#/runs/${encodeURIComponent(run)}/changes${search ? `?${search}` : ""}`;
}

function escapeRegExp(text: string): string {
  return text.replace(/[.+^${}()|[\]\\]/g, "\\$&");
}

/**
 * Whether a path matches the filter text. Plain text matches anywhere in the
 * path, ignoring case. A glob (`*.go`, `web/**`) matches the whole path; one
 * without a slash also matches the file name alone.
 */
export function matchesPath(pattern: string, path: string): boolean {
  const text = pattern.trim();
  if (!text) return true;
  if (!/[*?]/.test(text)) return path.toLowerCase().includes(text.toLowerCase());
  const source = text
    .split(/(\*\*\/?|\*|\?)/)
    .map((part) => (part === "**" || part === "**/" ? ".*" : part === "*" ? "[^/]*" : part === "?" ? "[^/]" : escapeRegExp(part)))
    .join("");
  const regex = new RegExp(`^${source}$`, "i");
  return regex.test(path) || (!text.includes("/") && regex.test(path.slice(path.lastIndexOf("/") + 1)));
}

export function matchesStatus(filter: StatusFilter, file: Change): boolean {
  if (filter === "any") return true;
  if (filter === "binary") return file.binary;
  if (filter === "uncommitted") return file.scope === "uncommitted" || file.scope === "untracked";
  return file.status === filter;
}

/** A short, stable hash of a string: FNV-1a, 32 bits, in hex. */
export function shortHash(text: string): string {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193);
  }
  return (hash >>> 0).toString(16).padStart(8, "0");
}

/** What the list says about a file: when it differs, the file changed since it was viewed. */
export function listSignature(file: Change): string {
  return shortHash([file.status, file.oldPath, file.binary, file.added ?? "", file.removed ?? "", file.scope].join("|"));
}

/** A viewed mark: the list signature and, when it was read, the hash of the patch seen. */
export interface ViewedMark {
  s: string;
  p?: string;
}

export type ViewedMarks = Record<string, ViewedMark>;

const viewedPrefix = "bulletfarm.changes-viewed.";
const viewedIndex = "bulletfarm.changes-viewed-runs";
/** Marks are kept for this many runs, the most recently marked first. */
export const viewedRunLimit = 50;

/** The viewed marks of one run on this device. Derived UI state: never sent to the server. */
export function readViewed(run: string): ViewedMarks {
  try {
    const parsed: unknown = JSON.parse(window.localStorage.getItem(viewedPrefix + run) ?? "{}");
    return parsed && typeof parsed === "object" ? (parsed as ViewedMarks) : {};
  } catch {
    return {};
  }
}

export function storeViewed(run: string, marks: ViewedMarks): void {
  try {
    const storage = window.localStorage;
    storage.setItem(viewedPrefix + run, JSON.stringify(marks));
    let runs: string[] = [];
    try {
      const parsed: unknown = JSON.parse(storage.getItem(viewedIndex) ?? "[]");
      if (Array.isArray(parsed)) runs = parsed.filter((item): item is string => typeof item === "string");
    } catch {
      runs = [];
    }
    runs = [run, ...runs.filter((item) => item !== run)];
    for (const old of runs.slice(viewedRunLimit)) storage.removeItem(viewedPrefix + old);
    storage.setItem(viewedIndex, JSON.stringify(runs.slice(0, viewedRunLimit)));
  } catch {
    // Storage blocked or full: the marks last until the page is closed.
  }
}

/** Viewed, changed since viewed, or neither. `patch` is the file's patch when it has been read. */
export function viewedState(mark: ViewedMark | undefined, file: Change, patch?: string): "viewed" | "changed" | "none" {
  if (!mark) return "none";
  if (mark.s !== listSignature(file)) return "changed";
  if (patch !== undefined && mark.p !== undefined && mark.p !== shortHash(patch)) return "changed";
  return "viewed";
}

const diffWrapKey = "bulletfarm.diff-wrap";

/** Wrap long lines in diffs: a per-device preference; unset follows the screen width. */
export function readWrap(): boolean | undefined {
  try {
    const value = window.localStorage.getItem(diffWrapKey);
    return value === null ? undefined : value === "true";
  } catch {
    return undefined;
  }
}

export function storeWrap(wrap: boolean): void {
  try {
    window.localStorage.setItem(diffWrapKey, String(wrap));
  } catch {
    // The choice still applies until the page is closed.
  }
}
