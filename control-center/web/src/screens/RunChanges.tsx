import { useCallback, useEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import type { components } from "../api/schema";
import {
  Banner, Button, ChangeTree, Checkbox, Dialog, Diff, EmptyState, IconButton, KeyValue, Link, Loader, Mono,
  orderChangeFiles, Panel, Row, SegmentedControl, Select, Skeleton, Stack, Switch, TextField,
  type ChangeTreeFile, type ChangeTreeGrouping, type ChangeTreePin, type DiffHandle, type DiffLineRef,
} from "../design-system";
import {
  changesHash, listSignature, matchesPath, matchesStatus, parseChangesQuery, readViewed, readWrap, shortHash,
  statusFilters, storeViewed, storeWrap, viewedState,
  type Change, type Changes, type ChangesQuery, type StatusFilter, type ViewedMarks,
} from "./changesView";

type RunDetail = components["schemas"]["RunDetail"];

/** One file's patch as read, keyed to the list entry it was read for. */
interface PatchEntry {
  signature: string;
  patch?: string;
  truncated?: boolean;
  lines?: number;
  error?: string;
  contextPatch?: string;
  contextLoading?: boolean;
}

/** The two-pane layout needs this much width (64rem). */
const wideWidth = 1024;
const filterId = "run-changes-filter";
const doneUnitStates = new Set(["closed", "merged", "integrated", "done", "skipped", "failed", "aborted"]);
const shortcuts: [string, string][] = [
  ["j / k", "Next or previous file"],
  ["n / p", "Next or previous change, across files"],
  ["] / [", "Next or previous unviewed file"],
  ["v", "Mark the file viewed, or not"],
  ["Shift+V", "Mark viewed and go to the next unviewed file"],
  ["Enter / o", "Open the focused file in the list"],
  ["Esc", "Back to the file list"],
  ["/", "Filter files"],
  ["w", "Wrap long lines"],
  ["c", "Copy the file's path"],
  ["?", "These shortcuts"],
];

function short(sha: string | undefined): string {
  return (sha ?? "").slice(0, 12);
}

function changeCount(patch: string | undefined): number {
  return patch ? patch.split("\n").filter((line) => line.startsWith("@@ ")).length : 0;
}

function plural(count: number, word: string): string {
  return `${count.toLocaleString("en-US")} ${word}${count === 1 ? "" : "s"}`;
}

function changesUrl(run: string, path?: string, context?: string): string {
  const params = new URLSearchParams();
  if (path) params.set("path", path);
  if (context) params.set("context", context);
  const search = params.toString();
  return `/api/v1/runs/${encodeURIComponent(run)}/changes${search ? `?${search}` : ""}`;
}

/** Where focus may be for the tab's shortcuts: inside the tab, or on the page around it, never in a text field. */
function shortcutsAllowed(root: HTMLElement | null): boolean {
  const active = document.activeElement;
  if (!root || !active) return false;
  if (!(root.contains(active) || active.contains(root))) return false;
  if (active.closest("dialog")) return false;
  const tag = active.tagName;
  return !(tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || (active as HTMLElement).isContentEditable);
}

/** A run's changed files: a navigator of files and one file's diff, with filters, viewed marks and keyboard moves. */
export function RunChanges({ run }: { run: string }) {
  const [list, setList] = useState<Changes>();
  const [listError, setListError] = useState("");
  const [readAt, setReadAt] = useState<Date>();
  const [reading, setReading] = useState(false);
  const [detail, setDetail] = useState<RunDetail>();
  // The run has been read, or could not be: until then the pinned spec folder, and so the list's order, is unknown.
  const [detailSettled, setDetailSettled] = useState(false);
  const [query, setQuery] = useState<ChangesQuery>(() => parseChangesQuery(window.location.hash));
  const [patches, setPatches] = useState<Record<string, PatchEntry>>({});
  const [viewed, setViewed] = useState<ViewedMarks>(() => readViewed(run));
  const [groupBy, setGroupBy] = useState<ChangeTreeGrouping>("folder");
  const [wide, setWide] = useState(true);
  const [wrapChoice, setWrapChoice] = useState<boolean | undefined>(() => readWrap());
  const [missing, setMissing] = useState("");
  const [shortcutsOpen, setShortcutsOpen] = useState(false);
  const [copied, setCopied] = useState(false);
  const [changeIndex, setChangeIndex] = useState(-1);
  const rootRef = useRef<HTMLDivElement>(null);
  const navRef = useRef<HTMLDivElement>(null);
  const paneRef = useRef<HTMLDivElement>(null);
  const diffRef = useRef<DiffHandle>(null);
  const pendingChange = useRef<"first" | "last" | null>(null);
  const requested = useRef(new Set<string>());
  const wrap = wrapChoice ?? !wide;

  // The list: on open, when the window regains focus, and on Retry. A refetch keeps what is shown.
  const loadList = useCallback(async () => {
    setReading(true);
    try {
      const response = await fetch(changesUrl(run));
      const data = await response.json();
      if (!response.ok) throw new Error(data.message || "Could not read changed files.");
      setList(data);
      setListError("");
      setReadAt(new Date());
    } catch (err) {
      setListError(err instanceof Error ? err.message : "Could not read changed files.");
    } finally {
      setReading(false);
    }
  }, [run]);

  useEffect(() => {
    void loadList();
    const onFocus = () => { if (!document.hidden) void loadList(); };
    window.addEventListener("focus", onFocus);
    document.addEventListener("visibilitychange", onFocus);
    return () => {
      window.removeEventListener("focus", onFocus);
      document.removeEventListener("visibilitychange", onFocus);
    };
  }, [loadList]);

  // The run's type, spec folder, phase and units: for the pinned group and the banners.
  useEffect(() => {
    const controller = new AbortController();
    (async () => {
      try {
        const response = await fetch(`/api/v1/runs/${encodeURIComponent(run)}?progressOnly=true`, { signal: controller.signal });
        const data: RunDetail = await response.json();
        if (response.ok && data?.run && !controller.signal.aborted) setDetail(data);
      } catch {
        // Without it the tab still works: no pinned spec folder and no unit banner.
      }
      if (!controller.signal.aborted) setDetailSettled(true);
    })();
    return () => controller.abort();
  }, [run]);

  // The URL is the selection: back and forward move between files.
  useEffect(() => {
    const onNavigate = () => {
      if (/\/changes(\?|$)/.test(window.location.hash)) setQuery(parseChangesQuery(window.location.hash));
    };
    window.addEventListener("popstate", onNavigate);
    window.addEventListener("hashchange", onNavigate);
    return () => {
      window.removeEventListener("popstate", onNavigate);
      window.removeEventListener("hashchange", onNavigate);
    };
  }, []);

  // Wide is two panes; narrower takes turns between the list and one diff.
  useEffect(() => {
    const root = rootRef.current;
    const measure = () => setWide((root?.clientWidth || window.innerWidth) >= wideWidth);
    measure();
    if (!root || typeof ResizeObserver === "undefined") {
      window.addEventListener("resize", measure);
      return () => window.removeEventListener("resize", measure);
    }
    const observer = new ResizeObserver(measure);
    observer.observe(root);
    return () => observer.disconnect();
  }, []);

  const navigate = useCallback((next: ChangesQuery, mode: "push" | "replace") => {
    const hash = changesHash(run, next);
    if (window.location.hash !== hash) {
      if (mode === "push") window.history.pushState(null, "", hash);
      else window.history.replaceState(null, "", hash);
    }
    setQuery(next);
  }, [run]);

  const files = useMemo(() => list?.files ?? [], [list]);
  const byPath = useMemo(() => new Map(files.map((file) => [file.path, file])), [files]);
  const source = detail?.run?.source ?? "";
  const pinned = useMemo<ChangeTreePin | undefined>(
    () => (detail?.run?.kind === "feature" && source && !/^[a-z]+:\/\//i.test(source) ? { label: source, prefix: source } : undefined),
    [detail?.run?.kind, source],
  );
  const viewedOf = useCallback((file: Change) => viewedState(viewed[file.path], file, patches[file.path]?.patch), [viewed, patches]);
  const filtered = useMemo(
    () => files.filter((file) => matchesPath(query.q, file.path) && matchesStatus(query.status, file) && !(query.hideViewed && viewedOf(file) === "viewed")),
    [files, query.q, query.status, query.hideViewed, viewedOf],
  );
  const treeFiles = useMemo<ChangeTreeFile[]>(() => filtered.map((file) => {
    const state = viewedOf(file);
    return {
      id: file.path, path: file.path, oldPath: file.oldPath || undefined, status: file.status, binary: file.binary,
      added: file.added, removed: file.removed, scope: file.scope, viewed: state === "viewed", changedSinceViewed: state === "changed",
    };
  }), [filtered, viewedOf]);
  const order = useMemo(() => orderChangeFiles(treeFiles, groupBy, pinned).map((file) => file.path), [treeFiles, groupBy, pinned]);
  const selectedPath = query.file && byPath.has(query.file) ? query.file : undefined;
  const selected = selectedPath ? byPath.get(selectedPath) : undefined;
  const entry = selectedPath ? patches[selectedPath] : undefined;
  const signature = selected ? listSignature(selected) : "";
  const filtersOn = query.q !== "" || query.status !== "any" || query.hideViewed;

  // A deep-linked file that is no longer changed: say so and show the first file instead.
  useEffect(() => {
    if (!list || list.state !== "ready" || !query.file || byPath.has(query.file)) return;
    setMissing(query.file);
    navigate({ ...query, file: undefined, line: undefined }, "replace");
  }, [list, query, byPath, navigate]);

  // Wide, with nothing selected: the first unviewed file in the list's order opens, once that order is known.
  useEffect(() => {
    if (!wide || !list || list.state !== "ready" || query.file || !detailSettled) return;
    const first = order.find((path) => { const file = byPath.get(path); return file && viewedOf(file) !== "viewed"; }) ?? order[0];
    if (first) navigate({ ...query, file: first, line: undefined }, "replace");
  }, [wide, list, query, order, byPath, viewedOf, navigate, detailSettled]);

  // A filter that hides the open file moves to the first file it shows (unviewed first), or to none.
  useEffect(() => {
    if (!list || list.state !== "ready" || !selectedPath || order.includes(selectedPath)) return;
    const first = order.find((path) => { const file = byPath.get(path); return file && viewedOf(file) !== "viewed"; }) ?? order[0];
    navigate({ ...query, file: first, line: undefined }, "replace");
  }, [list, query, selectedPath, order, byPath, viewedOf, navigate]);

  const fetchPatch = useCallback(async (path: string, sig: string, context?: "all") => {
    const key = `${path}\0${sig}\0${context ?? ""}`;
    if (requested.current.has(key)) return;
    requested.current.add(key);
    if (context) setPatches((current) => ({ ...current, [path]: { ...(current[path] ?? { signature: sig }), contextLoading: true } }));
    try {
      const response = await fetch(changesUrl(run, path, context));
      const data = await response.json();
      if (response.status === 400) {
        requested.current.delete(key);
        setMissing(path);
        void loadList();
        return;
      }
      if (!response.ok) throw new Error(data.message || "Could not read this patch.");
      const result = (data as Changes).selected;
      setPatches((current) => {
        const before = current[path];
        const base = before && before.signature === sig ? before : { signature: sig };
        return {
          ...current,
          [path]: context
            ? { ...base, contextPatch: result?.patch ?? "", contextLoading: false }
            : { ...base, patch: result?.patch ?? "", truncated: result?.truncated, lines: result?.lines, error: undefined },
        };
      });
    } catch (err) {
      requested.current.delete(key);
      const message = err instanceof Error ? err.message : "Could not read this patch.";
      setPatches((current) => ({ ...current, [path]: { ...(current[path] ?? { signature: sig }), error: context ? current[path]?.error : message, contextLoading: false } }));
    }
  }, [run, loadList]);

  // The selected patch, then its neighbours, so moving to them is instant.
  useEffect(() => {
    if (!selected) return;
    if (entry?.signature !== signature || entry.patch === undefined) {
      void fetchPatch(selected.path, signature);
      return;
    }
    const at = order.indexOf(selected.path);
    for (const path of [order[at + 1], order[at - 1]]) {
      const file = path ? byPath.get(path) : undefined;
      if (file && !file.binary && patches[file.path]?.signature !== listSignature(file)) void fetchPatch(file.path, listSignature(file));
    }
  }, [selected, signature, entry, order, byPath, patches, fetchPatch]);

  // A new file starts before its first change; n or p from the last file lands on its first or last.
  useEffect(() => {
    setChangeIndex(-1);
  }, [selectedPath]);
  useEffect(() => {
    if (!pendingChange.current || entry?.patch === undefined) return;
    const count = changeCount(entry.patch);
    const index = pendingChange.current === "first" ? 0 : count - 1;
    pendingChange.current = null;
    if (count > 0 && diffRef.current?.showChange(index)) setChangeIndex(index);
  }, [entry?.patch]);

  const select = useCallback((path: string | undefined, mode: "push" | "replace" = "push") => {
    setMissing("");
    navigate({ ...query, file: path, line: undefined }, mode);
  }, [navigate, query]);

  function step(paths: string[], offset: number): string | undefined {
    if (paths.length === 0) return undefined;
    const at = selectedPath ? paths.indexOf(selectedPath) : -1;
    if (at < 0) return offset > 0 ? paths[0] : paths[paths.length - 1];
    return paths[at + offset];
  }

  function nextUnviewed(offset: 1 | -1, marks = viewed): string | undefined {
    const at = selectedPath ? order.indexOf(selectedPath) : -1;
    for (let i = at + offset; i >= 0 && i < order.length; i += offset) {
      const file = byPath.get(order[i] as string);
      if (file && viewedState(marks[file.path], file, patches[file.path]?.patch) !== "viewed") return file.path;
    }
    return undefined;
  }

  function markViewed(path: string, on: boolean): ViewedMarks {
    const file = byPath.get(path);
    const marks: ViewedMarks = Object.fromEntries(Object.entries(viewed).filter(([key]) => key !== path));
    if (on && file) {
      const patch = patches[path]?.signature === listSignature(file) ? patches[path]?.patch : undefined;
      marks[path] = { s: listSignature(file), p: patch === undefined ? undefined : shortHash(patch) };
    }
    setViewed(marks);
    storeViewed(run, marks);
    return marks;
  }

  function moveChange(offset: 1 | -1) {
    const count = changeCount(entry?.patch);
    const next = changeIndex + offset;
    if (next >= 0 && next < count && diffRef.current?.showChange(next)) {
      setChangeIndex(next);
      return;
    }
    const file = step(order, offset);
    if (file) {
      pendingChange.current = offset > 0 ? "first" : "last";
      select(file);
    }
  }

  async function copyPath() {
    if (!selectedPath) return;
    try {
      await navigator.clipboard.writeText(selectedPath);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 2000);
    } catch {
      setCopied(false);
    }
  }

  function focusNavigator() {
    navRef.current?.querySelector<HTMLElement>('[tabindex="0"]')?.focus();
  }

  function setWrap(next: boolean) {
    setWrapChoice(next);
    storeWrap(next);
  }

  // The keyboard map, read fresh on every key.
  const onKey = useRef<(event: KeyboardEvent) => void>(() => undefined);
  onKey.current = (event: KeyboardEvent) => {
    if (event.ctrlKey || event.metaKey || event.altKey || event.defaultPrevented) return;
    if (!shortcutsAllowed(rootRef.current)) return;
    let handled = true;
    switch (event.key) {
      case "j": { const file = step(order, 1); if (file) select(file); break; }
      case "k": { const file = step(order, -1); if (file) select(file); break; }
      case "n": moveChange(1); break;
      case "p": moveChange(-1); break;
      case "]": { const file = nextUnviewed(1); if (file) select(file); break; }
      case "[": { const file = nextUnviewed(-1); if (file) select(file); break; }
      case "v": if (selectedPath) markViewed(selectedPath, viewedOf(selected as Change) !== "viewed"); break;
      case "V": if (selectedPath) { const marks = markViewed(selectedPath, true); const file = nextUnviewed(1, marks); if (file) select(file); } break;
      case "/": document.getElementById(filterId)?.focus(); break;
      case "w": setWrap(!wrap); break;
      case "c": void copyPath(); break;
      case "?": setShortcutsOpen(true); break;
      case "Escape": if (!wide && selectedPath) select(undefined); else focusNavigator(); break;
      default: handled = false;
    }
    if (handled) event.preventDefault();
  };
  useEffect(() => {
    const listener = (event: KeyboardEvent) => onKey.current(event);
    document.addEventListener("keydown", listener);
    return () => document.removeEventListener("keydown", listener);
  }, []);

  function onLineSelect(line: DiffLineRef, extend: boolean) {
    const anchor = query.line;
    const target = extend && anchor && anchor.side === line.side
      ? { side: line.side, from: Math.min(anchor.from, line.number), to: Math.max(anchor.from, line.number) }
      : { side: line.side, from: line.number };
    navigate({ ...query, line: target }, "replace");
  }

  // A new file in a page scrolled far down: bring the top of its diff back into view.
  useEffect(() => {
    const pane = paneRef.current;
    if (selectedPath && pane && pane.getBoundingClientRect().top < 0) pane.scrollIntoView?.({ block: "start" });
  }, [selectedPath]);

  return <div ref={rootRef}>
    {body()}
    <Dialog open={shortcutsOpen} onClose={() => setShortcutsOpen(false)} title="Shortcuts">
      <KeyValue items={shortcuts.map(([key, action]) => ({ label: key, value: action }))} />
    </Dialog>
  </div>;

  function body() {
  // ── States without a list ────────────────────────────────────────────
  if (!list && listError) {
    return <EmptyState title="Could not read" action={<Button onClick={() => void loadList()} loading={reading}>Retry</Button>}>
      Changed files could not be read: {listError}
    </EmptyState>;
  }
  if (!list) return <Skeleton label="Reading changed files" variant="table" rows={8} />;
  if (list.state === "worktree_unavailable") {
    return <EmptyState title="No worktree here">This run&apos;s checkout is missing on this host or is not owned by the run. Reading changes never creates one.</EmptyState>;
  }
  if (list.state === "baseline_unavailable") {
    return <EmptyState title="No recorded baseline">This legacy run never pinned its starting commit, so no comparison is guessed.</EmptyState>;
  }

  // ── The comparing line, banners and filters ──────────────────────────
  const phase = detail?.phase ?? "";
  const architectPhase = /prepar|queu|clarif|plan|design|review|approv/.test(phase);
  const committed = files.filter((file) => file.scope === "committed").length;
  const uncommitted = files.filter((file) => file.scope === "uncommitted").length;
  const untracked = files.filter((file) => file.scope === "untracked").length;
  const viewedCount = files.filter((file) => viewedOf(file) === "viewed").length;
  const openUnits = (detail?.units ?? []).filter((unit) => !doneUnitStates.has(unit.status)).length;
  const kind = detail?.run?.kind;

  let banner = null;
  if (listError) {
    banner = <Banner tone="bad" action={<Button size="sm" onClick={() => void loadList()} loading={reading}>Retry</Button>}>
      Showing changes read at {readAt?.toLocaleTimeString("en-US", { hour: "2-digit", minute: "2-digit" }) ?? "an earlier time"}. {listError}
    </Banner>;
  } else if (missing) {
    banner = <Banner tone="idle">{missing} is no longer changed in this run.</Banner>;
  } else if (uncommitted + untracked > 0) {
    banner = <Banner tone="idle" action={query.status === "uncommitted" ? undefined : <Button size="sm" onClick={() => navigate({ ...query, status: "uncommitted" }, "replace")}>Show them</Button>}>
      {plural(uncommitted + untracked, "file")} {uncommitted + untracked === 1 ? "is" : "are"} not committed yet. The draft is built from commits only.
    </Banner>;
  } else if (detail?.flow !== "direct" && !detail?.run.lightRework && (phase === "implementing" || (openUnits > 0 && kind === "feature" && !architectPhase))) {
    // Solo works in the run's own worktree: a direct run's changes show as they are made.
    banner = <Banner tone="wait" action={<Link href={`#/runs/${encodeURIComponent(run)}`}>Progress</Link>}>
      {openUnits > 0 ? `${plural(openUnits, "unit")} ${openUnits === 1 ? "is" : "are"} still working in ${openUnits === 1 ? "its own worktree" : "their own worktrees"}.` : "Hands work in their own unit worktrees."} Their changes appear here after integration.
    </Banner>;
  }

  const comparing = <Panel>
    <KeyValue items={[
      { label: "Base", data: true, value: <>{list.baseCommit ? <Mono>{short(list.baseCommit)}</Mono> : "unknown"} {kind === "qa" ? "tested revision" : "pinned at dispatch"}</> },
      ...(list.headCommit ? [{ label: "Head", data: true, value: <><Mono>{short(list.headCommit)}</Mono>{list.branch ? <> on <Mono>{list.branch}</Mono></> : null} and the working tree</> }] : []),
      ...(list.totals ? [{ label: "Totals", data: true, value: `${plural(list.totals.files, "file")} · +${list.totals.added.toLocaleString("en-US")} −${list.totals.removed.toLocaleString("en-US")}` }] : []),
      ...(list.state === "ready" ? [{ label: "Scope", value: `${committed} committed · ${uncommitted} uncommitted · ${untracked} untracked` },
        { label: "Viewed", value: `${viewedCount} of ${plural(files.length, "file")}` }] : []),
      { label: "Worktree", data: true, value: <Mono>{list.worktree}</Mono> },
    ]} />
  </Panel>;

  if (list.state === "empty") {
    return <Stack gap={4}>
      {banner}
      {comparing}
      <EmptyState title="No changes">
        {architectPhase ? "The Architect has not committed anything yet." : `The worktree matches ${short(list.baseCommit)}.`}
      </EmptyState>
    </Stack>;
  }

  const filters = <Row gap={3} align="end">
    <div style={{ flex: "1 1 16rem", minWidth: 0 }}>
      <TextField id={filterId} type="search" label="Filter files" labelHidden placeholder="Filter files: path or glob (*.go, web/**)" data
        value={query.q} onChange={(value) => navigate({ ...query, q: value }, "replace")} />
    </div>
    <Select<StatusFilter> label="Status" labelHidden options={statusFilters} value={query.status}
      onChange={(value) => navigate({ ...query, status: value }, "replace")} />
    <SegmentedControl<ChangeTreeGrouping> label="Group files" size="sm" value={groupBy} onChange={setGroupBy}
      options={[{ value: "folder", label: "Folder" }, { value: "flat", label: "Flat" }]} />
    <Checkbox label="Hide viewed" checked={query.hideViewed} onChange={(checked) => navigate({ ...query, hideViewed: checked }, "replace")} />
    <span role="status">{filtered.length === files.length ? plural(files.length, "file") : `${filtered.length} of ${plural(files.length, "file")}`}</span>
    {filtersOn ? <Button size="sm" tone="ghost" onClick={() => navigate({ ...query, q: "", status: "any", hideViewed: false }, "replace")}>Clear filters</Button> : null}
  </Row>;

  const navigator = filtered.length === 0
    ? <EmptyState title="No files match" headingLevel={3} action={<Button size="sm" onClick={() => navigate({ ...query, q: "", status: "any", hideViewed: false }, "replace")}>Clear filters</Button>}>
      No changed file matches these filters.
    </EmptyState>
    : <ChangeTree label="Changed files" files={treeFiles} groupBy={groupBy} pinned={pinned} selectedId={selectedPath} onSelect={(path) => select(path)} />;

  // ── The diff pane ─────────────────────────────────────────────────────
  const position = selectedPath ? order.indexOf(selectedPath) : -1;
  const previousFile = step(order, -1);
  const nextFile = step(order, 1);
  const count = changeCount(entry?.patch);
  const state = selected ? viewedOf(selected) : "none";
  const patchReady = entry?.signature === signature && entry.patch !== undefined;
  const diffPane = selected ? <Stack gap={3}>
    {entry?.error && !patchReady ? <Banner tone="bad" action={<Button size="sm" onClick={() => void fetchPatch(selected.path, signature)}>Retry</Button>}>{entry.error}</Banner> : null}
    {patchReady && entry?.truncated ? <Banner tone="idle">
      This patch is too large to show whole: the first part of its {entry.lines?.toLocaleString("en-US")} lines is shown. Open the file in <Mono>{list.worktree}</Mono>.
    </Banner> : null}
    {!patchReady && !selected.binary ? (entry?.error ? null : <Skeleton label={`Reading the patch of ${selected.path}`} lines={6} />) : <Diff key={selected.path} ref={diffRef} path={selected.path} oldPath={selected.oldPath} status={selected.status} binary={selected.binary}
      patch={patchReady ? entry?.patch ?? "" : ""} scope={selected.scope} wrap={wrap}
      counts={selected.added !== undefined && selected.removed !== undefined ? { added: selected.added, removed: selected.removed } : undefined}
      targetLines={query.line} onLineSelect={onLineSelect}
      contextPatch={entry?.signature === signature ? entry?.contextPatch : undefined} contextLoading={entry?.contextLoading}
      onRequestContext={selected.binary || entry?.truncated ? undefined : () => void fetchPatch(selected.path, signature, "all")}
      actions={<>
        <IconButton icon="copy" size="sm" tone="ghost" label={copied ? "Path copied" : "Copy path"} aria-keyshortcuts="c" onClick={() => void copyPath()} />
        <Switch label="Wrap" checked={wrap} onChange={setWrap} />
        <Checkbox label="Viewed" checked={state === "viewed"} onChange={(checked) => markViewed(selected.path, checked)} />
      </>} />}
    {state === "changed" ? <Banner tone="idle">This file changed after you marked it viewed.</Banner> : null}
    <Row gap={2} justify="between">
      <Button size="sm" disabled={!previousFile} aria-keyshortcuts="k" onClick={() => previousFile && select(previousFile)}>‹ Previous file</Button>
      <Row gap={2}>
        <Button size="sm" disabled={!(count > 0 && changeIndex > 0) && !previousFile} aria-keyshortcuts="p" onClick={() => moveChange(-1)}>Previous change</Button>
        <span>{count === 0 ? "No changes to step through" : `Change ${Math.max(changeIndex + 1, 1)} of ${count}`}</span>
        <Button size="sm" disabled={!(count > 0 && changeIndex < count - 1) && !nextFile} aria-keyshortcuts="n" onClick={() => moveChange(1)}>Next change</Button>
      </Row>
      <Button size="sm" disabled={!nextFile} aria-keyshortcuts="j" onClick={() => nextFile && select(nextFile)}>Next file ›</Button>
    </Row>
  </Stack> : <EmptyState title="Select a file" headingLevel={3}>Choose a file from the list to read its changes.</EmptyState>;

  const help = <Row gap={2} justify="end">
    {reading ? <Loader label="Reading changed files" /> : null}
    <Button size="sm" tone="ghost" aria-keyshortcuts="?" onClick={() => setShortcutsOpen(true)}>Keyboard shortcuts</Button>
  </Row>;

  const twoPanes: CSSProperties = { display: "grid", gridTemplateColumns: "var(--bf-column-lg) minmax(0, 1fr)", gap: "var(--bf-space-4)", alignItems: "start" };
  const stickyNav: CSSProperties = { position: "sticky", top: "var(--bf-space-4)", maxHeight: "calc(100vh - var(--bf-space-6))", overflowY: "auto" };
  const stickyBar: CSSProperties = { position: "sticky", top: 0, zIndex: "var(--bf-z-sticky)" };

  return <Stack gap={4}>
      {banner}
      {comparing}
      {(wide || !selected) && filters}
      {wide ? <div style={twoPanes}>
        <div ref={navRef} style={stickyNav}>{navigator}</div>
        <div ref={paneRef} style={{ minWidth: 0 }}>{diffPane}</div>
      </div> : selected ? <>
        <div style={stickyBar}>
          <Panel>
            <Row gap={2} wrap={false}>
              <Button size="sm" aria-keyshortcuts="Escape" onClick={() => select(undefined)}>← Files</Button>
              <span>{position >= 0 ? `${position + 1} / ${order.length}` : ""}</span>
              <div style={{ flex: "1 1 auto", minWidth: 0, overflow: "hidden" }}><Mono>{selected.path.slice(selected.path.lastIndexOf("/") + 1)}</Mono></div>
              <Button size="sm" disabled={!previousFile} onClick={() => previousFile && select(previousFile)}>Prev</Button>
              <Button size="sm" disabled={!nextFile} onClick={() => nextFile && select(nextFile)}>Next</Button>
            </Row>
          </Panel>
        </div>
        <div ref={paneRef}>{diffPane}</div>
      </> : <div ref={navRef}>{navigator}</div>}
      {help}
    </Stack>;
  }
}
