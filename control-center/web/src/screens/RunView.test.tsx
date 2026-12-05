import { act, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { RunView } from "./RunView";

const run = (id: string) => ({ id, kind: "feature", title: id, status: "open", progress: { closed: 0, total: 0 } });

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

it("shows the current step, waiting owner and advance guidance on run cards", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runs: [{
    ...run("feature-one"),
    nextAction: { state: "waiting", currentStep: "Design review", waitingFor: "Operator approval", advanceBy: "Approve or revise the plan" },
  }] })));
  render(<RunView id="" view="progress" />);
  expect(await screen.findByText("Design review")).toBeVisible();
  expect(screen.getByText("Operator approval")).toBeVisible();
  expect(screen.getByText("Approve or revise the plan")).toBeVisible();
  expect(screen.getByText("open")).toHaveAttribute("data-tone", "wait");
});

it("opens Changes directly for a selected feature", async () => {
  const request = vi.fn()
    .mockResolvedValueOnce(Response.json({ run: run("demo-run"), units: [] }))
    .mockResolvedValueOnce(Response.json({ runId: "demo-run", state: "empty", baseCommit: "abc", worktree: "/tmp/demo", files: [] }));
  vi.stubGlobal("fetch", request);
  render(<RunView id="demo-run" view="changes" />);
  expect(await screen.findByText("No changes")).toBeVisible();
  expect(screen.getByRole("tab", { name: "Changes", selected: true })).toBeVisible();
  expect(request.mock.calls[1]?.[0]).toBe("/api/v1/runs/demo-run/changes");
});

it("sequences polls and marks retained runs stale after a failed refresh", async () => {
  vi.useFakeTimers();
  let finishFirst!: (response: Response) => void;
  const first = new Promise<Response>(resolve => { finishFirst = resolve; });
  const request = vi.fn()
    .mockImplementationOnce(() => first)
    .mockResolvedValueOnce(new Response(null, { status: 503 }))
    .mockResolvedValueOnce(Response.json({ runs: [run("new-run")] }));
  vi.stubGlobal("fetch", request);
  render(<RunView id="" view="progress" />);
  expect(request).toHaveBeenCalledTimes(1);

  await act(async () => { vi.advanceTimersByTime(30_000); });
  expect(request).toHaveBeenCalledTimes(1);
  await act(async () => { finishFirst(Response.json({ runs: [run("old-run")] })); await first; });
  expect(screen.getByText("old-run")).toBeVisible();

  await act(async () => { vi.advanceTimersByTime(15_000); });
  expect(request).toHaveBeenCalledTimes(2);
  expect(screen.getByText(/Showing stale data from the last successful refresh/)).toBeVisible();
  expect(screen.getByText("old-run")).toBeVisible();

  await act(async () => { vi.advanceTimersByTime(15_000); });
  expect(request).toHaveBeenCalledTimes(3);
  expect(screen.getByText("new-run")).toBeVisible();
  expect(screen.queryByText(/Showing stale data/)).toBeNull();
  expect(screen.queryByText("old-run")).toBeNull();
});
