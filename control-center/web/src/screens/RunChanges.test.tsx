import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { RunChanges } from "./RunChanges";

const base = "0123456789abcdef0123456789abcdef01234567";
const head = "fedcba9876543210fedcba9876543210fedcba98";
const files = [
  { path: "src/cart/total.ts", oldPath: "", status: "modified", binary: false, added: 2, removed: 1, scope: "committed" },
  { path: "specs/gift-cards/design.md", oldPath: "", status: "added", binary: false, added: 3, removed: 0, scope: "untracked" },
  { path: "src/cart/summary.ts", oldPath: "src/cart/old-summary.ts", status: "renamed", binary: false, added: 0, removed: 0, scope: "committed" },
  { path: "public/logo.png", oldPath: "", status: "modified", binary: true, scope: "uncommitted" },
];
const list = {
  runId: "demo-run", state: "ready", baseCommit: base, headCommit: head, branch: "bulletfarm/run-demo-run",
  worktree: "/tmp/demo-run", totals: { files: 4, added: 5, removed: 1 }, files,
};
const patches: Record<string, string> = {
  "src/cart/total.ts": "@@ -1,3 +1,4 @@ export function total()\n const a = 1;\n-const b = 2;\n+const b = 3;\n+const c = 4;\n const d = 5;\n@@ -20,3 +21,3 @@\n x\n-y\n+z\n w\n",
  "specs/gift-cards/design.md": "@@ -0,0 +1,3 @@\n+# Design\n+\n+Hold the balance.\n",
  "src/cart/summary.ts": "",
  "public/logo.png": "Binary files a/public/logo.png and b/public/logo.png differ\n",
};
const fullTotal = Array.from({ length: 30 }, (_, i) => (i === 1 ? "-const b = 2;\n+const b = 3;\n+const c = 4;" : i === 20 ? "-y\n+z" : ` line ${i + 1}`)).join("\n") + "\n";

type Handler = (url: URL) => Response | undefined;

function serve(options: { detail?: object; list?: object; handler?: Handler } = {}) {
  const request = vi.fn(async (input: string) => {
    const url = new URL(input, "http://localhost");
    const custom = options.handler?.(url);
    if (custom) return custom;
    if (url.pathname === "/api/v1/runs/demo-run") {
      return Response.json(options.detail ?? { run: { id: "demo-run", title: "Gift cards", status: "open", owned: true, progress: { closed: 0, total: 0 }, kind: "feature", source: "specs/gift-cards" }, units: [], phase: "draft" });
    }
    const path = url.searchParams.get("path");
    if (!path) return Response.json(options.list ?? list);
    if (!(path in patches)) return Response.json({ error: "bad_request", message: "The requested path is not changed in this run." }, { status: 400 });
    const file = files.find((item) => item.path === path);
    const patch = url.searchParams.get("context") === "all" ? `@@ -1,30 +1,31 @@\n${fullTotal}` : patches[path];
    return Response.json({ ...list, selected: { ...file, patch } });
  });
  vi.stubGlobal("fetch", request);
  return request;
}

function patchCalls(request: ReturnType<typeof serve>): string[] {
  return request.mock.calls.map(([input]) => String(input)).filter((input) => input.includes("path="));
}

function listCalls(request: ReturnType<typeof serve>): string[] {
  return request.mock.calls.map(([input]) => String(input)).filter((input) => input.endsWith("/changes"));
}

beforeEach(() => {
  window.localStorage.clear();
  window.history.replaceState(null, "", "#/runs/demo-run/changes");
});

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

it("shows a tree with the spec folder first, opens the first file and reads only patches after that", async () => {
  const request = serve();
  render(<RunChanges run="demo-run" />);
  const tree = await screen.findByRole("tree", { name: "Changed files" });
  const items = within(tree).getAllByRole("treeitem");
  await waitFor(() => expect(within(tree).getAllByRole("treeitem")[0]).toHaveAccessibleName(/^specs\/gift-cards, 1 file/));
  expect(within(tree).getByRole("treeitem", { name: /^src\/cart\/, 2 files, 2 added, 1 removed/ })).toBeVisible();
  expect(items.length).toBeGreaterThan(4);
  // The first unviewed file in tree order opens, and the URL names it.
  const design = within(tree).getByRole("treeitem", { name: /specs\/gift-cards\/design\.md, added, 3 added, 0 removed, untracked, not committed/ });
  await waitFor(() => expect(design).toHaveAttribute("aria-selected", "true"));
  expect(window.location.hash).toBe("#/runs/demo-run/changes?file=specs%2Fgift-cards%2Fdesign.md");
  expect(await screen.findByText("Hold the balance.")).toBeVisible();
  const lists = listCalls(request).length;
  fireEvent.click(within(tree).getByRole("treeitem", { name: /src\/cart\/total\.ts/ }));
  expect(await screen.findByText("const c = 4;")).toBeVisible();
  expect(window.location.hash).toBe("#/runs/demo-run/changes?file=src%2Fcart%2Ftotal.ts");
  expect(listCalls(request)).toHaveLength(lists);
  expect(patchCalls(request)).toContain("/api/v1/runs/demo-run/changes?path=src%2Fcart%2Ftotal.ts");
  // A rename reads "new ← old", and a binary file shows a B mark and no counts.
  expect(within(tree).getByRole("treeitem", { name: /src\/cart\/summary\.ts, renamed from src\/cart\/old-summary\.ts/ })).toHaveTextContent("summary.ts ← old-summary.ts");
  expect(within(tree).getByRole("treeitem", { name: /public\/logo\.png, modified, binary, not committed/ })).toHaveTextContent(/Bbinary.*logo\.png|logo\.png.*binary/);
});

it("opens the first file of the list as shown, waiting for the run that pins the spec folder first", async () => {
  let answer: (response: Response) => void = () => {};
  const detail = new Promise<Response>((resolve) => { answer = resolve; });
  serve({ handler: (url) => (url.pathname === "/api/v1/runs/demo-run" ? detail : undefined) as Response | undefined });
  render(<RunChanges run="demo-run" />);
  await screen.findByRole("tree", { name: "Changed files" });
  // Without the run, the order is not final: nothing opens yet, so public/logo.png is not chosen by accident.
  await new Promise((resolve) => setTimeout(resolve, 20));
  expect(window.location.hash).toBe("#/runs/demo-run/changes");
  answer(Response.json({ run: { id: "demo-run", title: "Gift cards", status: "open", owned: true, progress: { closed: 0, total: 0 }, kind: "feature", source: "specs/gift-cards" }, units: [], phase: "draft" }));
  await waitFor(() => expect(window.location.hash).toBe("#/runs/demo-run/changes?file=specs%2Fgift-cards%2Fdesign.md"));
});

it("states what is compared and that uncommitted files stay out of the draft", async () => {
  serve();
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByText("0123456789ab")).toBeVisible();
  expect(screen.getByText("fedcba987654")).toBeVisible();
  expect(screen.getByText("bulletfarm/run-demo-run")).toBeVisible();
  expect(screen.getByText("4 files · +5 −1")).toBeVisible();
  expect(screen.getByText("2 committed · 1 uncommitted · 1 untracked")).toBeVisible();
  expect(screen.getByText(/2 files are not committed yet\. The draft is built from commits only\./)).toBeVisible();
  fireEvent.click(screen.getByRole("button", { name: "Show them" }));
  expect(screen.getByRole("combobox", { name: "Status" })).toHaveValue("uncommitted");
  expect(screen.getByText("2 of 4 files")).toBeVisible();
  expect(window.location.hash).toContain("status=uncommitted");
});

it("moves off a file the filters hide: to the first file shown, or to none", async () => {
  window.history.replaceState(null, "", "#/runs/demo-run/changes?file=src%2Fcart%2Ftotal.ts");
  serve();
  render(<RunChanges run="demo-run" />);
  const tree = await screen.findByRole("tree", { name: "Changed files" });
  expect(await screen.findByText("const c = 4;")).toBeVisible();
  fireEvent.click(screen.getByRole("button", { name: "Show them" }));
  const design = within(tree).getByRole("treeitem", { name: /specs\/gift-cards\/design\.md/ });
  await waitFor(() => expect(design).toHaveAttribute("aria-selected", "true"));
  expect(window.location.hash).toBe("#/runs/demo-run/changes?file=specs%2Fgift-cards%2Fdesign.md&status=uncommitted");
  expect(await screen.findByText("Hold the balance.")).toBeVisible();
  expect(screen.queryByText("const c = 4;")).toBeNull();
  fireEvent.change(screen.getByRole("searchbox", { name: "Filter files" }), { target: { value: "nothing-matches" } });
  expect(await screen.findByText("No changed file matches these filters.")).toBeVisible();
  await waitFor(() => expect(window.location.hash).not.toContain("file="));
  expect(screen.getByRole("heading", { name: "Select a file" })).toBeVisible();
  expect(screen.queryByText("Hold the balance.")).toBeNull();
});

it("filters by path, glob and status, and clears the filters", async () => {
  serve();
  render(<RunChanges run="demo-run" />);
  const tree = await screen.findByRole("tree", { name: "Changed files" });
  fireEvent.change(screen.getByRole("searchbox", { name: "Filter files" }), { target: { value: "*.ts" } });
  await waitFor(() => expect(within(tree).queryByRole("treeitem", { name: /design\.md/ })).toBeNull());
  expect(screen.getByText("2 of 4 files")).toBeVisible();
  fireEvent.change(screen.getByRole("searchbox", { name: "Filter files" }), { target: { value: "nothing-here" } });
  expect(await screen.findByText("No files match")).toBeVisible();
  fireEvent.click(screen.getAllByRole("button", { name: "Clear filters" })[0] as HTMLElement);
  expect(await screen.findByRole("tree", { name: "Changed files" })).toBeVisible();
  expect(screen.getByText("4 files")).toBeVisible();
});

it("keeps viewed marks per device, hides viewed files, and says when a viewed file changed", async () => {
  serve();
  const view = render(<RunChanges run="demo-run" />);
  const tree = await screen.findByRole("tree", { name: "Changed files" });
  expect(await screen.findByText("Hold the balance.")).toBeVisible();
  fireEvent.click(screen.getByRole("checkbox", { name: "Viewed" }));
  const stored = JSON.parse(window.localStorage.getItem("bulletfarm.changes-viewed.demo-run") ?? "{}");
  expect(Object.keys(stored)).toEqual(["specs/gift-cards/design.md"]);
  expect(stored["specs/gift-cards/design.md"].p).toMatch(/^[0-9a-f]{8}$/);
  expect(within(tree).getByRole("treeitem", { name: /design\.md, .*, viewed$/ })).toBeVisible();
  expect(screen.getByText("1 of 4 files")).toBeVisible();
  fireEvent.click(screen.getByRole("checkbox", { name: "Hide viewed" }));
  await waitFor(() => expect(within(tree).queryByRole("treeitem", { name: /design\.md/ })).toBeNull());
  view.unmount();

  // The same file, now with more lines: its mark says it changed.
  window.history.replaceState(null, "", "#/runs/demo-run/changes");
  serve({ list: { ...list, files: files.map((file) => (file.path === "specs/gift-cards/design.md" ? { ...file, added: 9 } : file)) } });
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByRole("treeitem", { name: /design\.md, .*, changed since viewed$/ })).toBeVisible();
});

it("moves between files and marks them viewed from the keyboard", async () => {
  serve();
  render(<RunChanges run="demo-run" />);
  const tree = await screen.findByRole("tree", { name: "Changed files" });
  await waitFor(() => expect(window.location.hash).toContain("design.md"));
  fireEvent.keyDown(document, { key: "j" });
  await waitFor(() => expect(window.location.hash).toContain("file=public%2Flogo.png"));
  fireEvent.keyDown(document, { key: "k" });
  await waitFor(() => expect(window.location.hash).toContain("design.md"));
  await screen.findByText("Hold the balance.");
  fireEvent.keyDown(document, { key: "V" });
  await waitFor(() => expect(window.location.hash).toContain("file=public%2Flogo.png"));
  expect(within(tree).getByRole("treeitem", { name: /design\.md, .*, viewed$/ })).toBeVisible();
  fireEvent.keyDown(document, { key: "v" });
  expect(within(tree).getByRole("treeitem", { name: /logo\.png, .*, viewed$/ })).toBeVisible();
  fireEvent.keyDown(document, { key: "?" });
  expect(await screen.findByText("Next or previous unviewed file")).toBeInTheDocument();
});

it("keeps keys typed into the filter out of the shortcuts", async () => {
  serve();
  render(<RunChanges run="demo-run" />);
  await waitFor(() => expect(window.location.hash).toContain("design.md"));
  const filter = screen.getByRole("searchbox", { name: "Filter files" });
  fireEvent.keyDown(document, { key: "/" });
  expect(filter).toHaveFocus();
  fireEvent.keyDown(filter, { key: "j" });
  expect(window.location.hash).toContain("design.md");
});

it("opens a deep-linked file and line, and says when a linked file is no longer changed", async () => {
  window.history.replaceState(null, "", "#/runs/demo-run/changes?file=src%2Fcart%2Ftotal.ts&line=R3");
  serve();
  render(<RunChanges run="demo-run" />);
  const line = (await screen.findByText("const c = 4;")).closest("tr");
  expect(line).toHaveAttribute("data-target", "true");
  fireEvent.click(screen.getByRole("button", { name: "New line 22" }));
  expect(window.location.hash).toBe("#/runs/demo-run/changes?file=src%2Fcart%2Ftotal.ts&line=R22");
  fireEvent.click(screen.getByRole("button", { name: "New line 23" }), { shiftKey: true });
  expect(window.location.hash).toBe("#/runs/demo-run/changes?file=src%2Fcart%2Ftotal.ts&line=R22-R23");
});

it("falls back to the first file when a deep-linked file is not changed", async () => {
  window.history.replaceState(null, "", "#/runs/demo-run/changes?file=gone.ts");
  serve();
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByText("gone.ts is no longer changed in this run.")).toBeVisible();
  await waitFor(() => expect(window.location.hash).toContain("design.md"));
});

it("expands unchanged lines from one full-context read", async () => {
  window.history.replaceState(null, "", "#/runs/demo-run/changes?file=src%2Fcart%2Ftotal.ts");
  const request = serve();
  render(<RunChanges run="demo-run" />);
  await screen.findByText("const c = 4;");
  expect(screen.getByText("16 unchanged lines")).toBeVisible();
  fireEvent.click(screen.getAllByRole("button", { name: /^Expand all/ })[0] as HTMLElement);
  expect(await screen.findByText("line 10")).toBeVisible();
  expect(patchCalls(request)).toContain("/api/v1/runs/demo-run/changes?path=src%2Fcart%2Ftotal.ts&context=all");
  expect(screen.queryByText("16 unchanged lines")).toBeNull();
});

it("explains that Hands' work appears after integration while units are working", async () => {
  serve({
    list: { ...list, files: [files[0]], totals: { files: 1, added: 2, removed: 1 } },
    detail: { run: { id: "demo-run", title: "Gift cards", status: "open", owned: true, progress: { closed: 0, total: 2 }, kind: "feature", source: "specs/gift-cards" },
      phase: "implementing", units: [{ id: "u1", runId: "demo-run", title: "api", status: "open", type: "task" }, { id: "u2", runId: "demo-run", title: "web", status: "in_progress", type: "task" }] },
  });
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByText(/2 units are still working in their own worktrees\. Their changes appear here after integration\./)).toBeVisible();
  expect(screen.getByRole("link", { name: "Progress" })).toHaveAttribute("href", "#/runs/demo-run");
});

it("says nothing about Hands in a direct run, whose Solo works in the run's worktree", async () => {
  serve({ detail: { run: { id: "demo-run", title: "Gift cards", status: "open", owned: true, progress: { closed: 0, total: 0 }, kind: "feature" }, units: [], phase: "implementing", flow: "direct" },
    list: { ...list, files: files.slice(0, 1) } });
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByText(/pinned at dispatch/)).toBeVisible();
  expect(screen.queryByText(/Hands work/)).toBeNull();
});

it("distinguishes unavailable provenance, a missing worktree and an empty diff", async () => {
  serve({ list: { ...list, state: "baseline_unavailable", baseCommit: "", worktree: "", files: [] } });
  const view = render(<RunChanges run="demo-run" />);
  expect(await screen.findByText("No recorded baseline")).toBeVisible();
  view.unmount();
  serve({ list: { ...list, state: "worktree_unavailable", files: [] } });
  const second = render(<RunChanges run="demo-run" />);
  expect(await screen.findByText("No worktree here")).toBeVisible();
  second.unmount();
  serve({ list: { ...list, state: "empty", files: [], totals: { files: 0, added: 0, removed: 0 } } });
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByText("No changes")).toBeVisible();
  expect(screen.getByText("The worktree matches 0123456789ab.")).toBeVisible();
});

it("offers Retry when the list cannot be read, and keeps shown data when a refetch fails", async () => {
  let fail = true;
  serve({ handler: (url) => (fail && !url.searchParams.get("path") && url.pathname.endsWith("/changes") ? Response.json({ message: "gc is not running" }, { status: 502 }) : undefined) });
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByText(/Changed files could not be read: gc is not running/)).toBeVisible();
  fail = false;
  fireEvent.click(screen.getByRole("button", { name: "Retry" }));
  expect(await screen.findByRole("tree", { name: "Changed files" })).toBeVisible();
  fail = true;
  await act(async () => { window.dispatchEvent(new Event("focus")); });
  expect(await screen.findByText(/Showing changes read at .*gc is not running/)).toBeVisible();
  expect(screen.getByRole("tree", { name: "Changed files" })).toBeVisible();
  expect(screen.queryByRole("button", { name: /Refresh/ })).toBeNull();
});

it("takes turns between the list and one diff on a narrow screen", async () => {
  vi.stubGlobal("innerWidth", 400);
  serve();
  render(<RunChanges run="demo-run" />);
  const tree = await screen.findByRole("tree", { name: "Changed files" });
  expect(window.location.hash).toBe("#/runs/demo-run/changes");
  fireEvent.click(within(tree).getByRole("treeitem", { name: /src\/cart\/total\.ts/ }));
  expect(await screen.findByRole("button", { name: "← Files" })).toBeVisible();
  expect(screen.queryByRole("tree")).toBeNull();
  expect(screen.getByRole("switch", { name: /Wrap/ })).toHaveAttribute("aria-checked", "true");
  fireEvent.click(screen.getByRole("button", { name: "← Files" }));
  expect(await screen.findByRole("tree", { name: "Changed files" })).toBeVisible();
});
