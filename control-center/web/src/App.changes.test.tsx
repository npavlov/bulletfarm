import { render, screen, waitFor } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "./App";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

it("routes a changed-file deep link with its query to the run's changes tab", async () => {
  const run = { id: "demo-1", kind: "feature", title: "Export records", status: "open", owned: true, progress: { closed: 0, total: 0 }, source: "specs/export" };
  const file = { path: "src/export.ts", oldPath: "", status: "modified", binary: false, added: 1, removed: 1, scope: "committed" };
  const list = { runId: "demo-1", state: "ready", baseCommit: "a".repeat(40), headCommit: "b".repeat(40), worktree: "/tmp/demo-1", totals: { files: 1, added: 1, removed: 1 }, files: [file] };
  const request = vi.fn(async (url: string) => {
    if (url === "/api/v1/runs/demo-1?progressOnly=true") return Response.json({ run, units: [] });
    if (url === "/api/v1/runs/demo-1/changes") return Response.json(list);
    if (url.startsWith("/api/v1/runs/demo-1/changes?path=")) return Response.json({ ...list, selected: { ...file, patch: "@@ -1 +1 @@\n-old line\n+new line\n" } });
    return Response.json(url.includes("orders") ? { orders: [] } : url.includes("/runs") ? { runs: [run] } : []);
  });
  vi.stubGlobal("fetch", request);
  window.history.replaceState(null, "", "#/runs/demo-1/changes?file=src%2Fexport.ts&line=R1");
  render(<App />);
  expect(await screen.findByText("new line")).toBeVisible();
  expect(screen.getByText("new line").closest("tr")).toHaveAttribute("data-target", "true");
  expect(screen.getByRole("tab", { name: /Changed files/, selected: true })).toBeVisible();
  await waitFor(() => expect(request).toHaveBeenCalledWith("/api/v1/runs/demo-1/changes?path=src%2Fexport.ts"));
});
