import { fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { RunChanges } from "./RunChanges";

const file = { path: "src/new.ts", oldPath: "src/old.ts", status: "renamed", binary: false };
const result = { runId: "demo-run", state: "ready", baseCommit: "abc123", worktree: "/tmp/demo-run", files: [file] };

afterEach(() => { vi.restoreAllMocks(); vi.unstubAllGlobals(); });

it("lists files and fetches only the selected patch", async () => {
  const request = vi.fn()
    .mockResolvedValueOnce(Response.json(result))
    .mockResolvedValueOnce(Response.json({ ...result, selected: { ...file, patch: "@@ -1 +1 @@\n-old\n+new\n" } }));
  vi.stubGlobal("fetch", request);
  render(<RunChanges run="demo-run" />);
  expect(await screen.findByRole("button", { name: "src/old.ts → src/new.ts" })).toBeVisible();
  expect(request).toHaveBeenCalledTimes(1);
  expect(request.mock.calls[0]?.[0]).toBe("/api/v1/runs/demo-run/changes");
  fireEvent.click(screen.getByRole("button", { name: "src/old.ts → src/new.ts" }));
  expect(await screen.findByText("new")).toBeVisible();
  expect(request.mock.calls[1]?.[0]).toBe("/api/v1/runs/demo-run/changes?path=src%2Fnew.ts");
});

it("distinguishes unavailable provenance from an empty diff", async () => {
  vi.stubGlobal("fetch", vi.fn()
    .mockResolvedValueOnce(Response.json({ ...result, state: "baseline_unavailable", baseCommit: "", worktree: "", files: [] })));
  const view = render(<RunChanges run="legacy-run" />);
  expect(await screen.findByText("Baseline unavailable")).toBeVisible();
  view.unmount();
  vi.stubGlobal("fetch", vi.fn()
    .mockResolvedValueOnce(Response.json({ ...result, state: "empty", files: [] })));
  render(<RunChanges run="empty-run" />);
  expect(await screen.findByText("No changes")).toBeVisible();
});
