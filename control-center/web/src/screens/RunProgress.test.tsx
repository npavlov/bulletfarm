import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { RunProgress } from "./RunProgress";

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

it("shows every gate attempt per unit with trimmed output and could-not-run errors", async () => {
  const run = { id: "feature-one", kind: "feature", title: "Export", status: "open", progress: { closed: 0, total: 2 } };
  const detail = {
    run, units: [], proposalUrl: "https://github.com/example/widgets/pull/7",
    gates: [
      { id: "api-1", step: "test", unit: "api", attempt: 1, status: "closed", outcome: "fail", stdout: "first verification failed" },
      { id: "api-2", step: "test", unit: "api", attempt: 2, status: "closed", outcome: "error", stderr: "runner unavailable", truncated: true },
      { id: "ui-1", step: "test", unit: "ui", attempt: 1, status: "closed", outcome: "pass", stdout: "ui passed" },
    ],
  };
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(detail)));
  render(<RunProgress run="feature-one" />);
  expect(await screen.findByRole("link", { name: /Open pull or merge request/ })).toHaveAttribute("href", "https://github.com/example/widgets/pull/7");
  const api = await screen.findByRole("region", { name: "Gate attempts for api" });
  expect(screen.getByText("first verification failed")).toBeVisible();
  expect(within(api).getByText("Could not run")).toBeVisible();
  expect(screen.getByText("runner unavailable")).toBeVisible();
  expect(screen.getByText("[output truncated]")).toBeVisible();
  expect(within(api).getAllByRole("row")).toHaveLength(3);
  const ui = screen.getByRole("region", { name: "Gate attempts for ui" });
  expect(screen.getByText("ui passed")).toBeVisible();
  expect(within(ui).queryByText("Could not run")).toBeNull();
});

it("sequences polls, pauses in a hidden tab, and marks retained data stale", async () => {
  vi.useFakeTimers();
  vi.setSystemTime(new Date("2026-12-05T10:00:00Z"));
  let hidden = false;
  vi.spyOn(document, "hidden", "get").mockImplementation(() => hidden);
  let finishFirst!: (response: Response) => void;
  const first = new Promise<Response>(resolve => { finishFirst = resolve; });
  const detail = {
    run: { id: "feature-one", kind: "feature", title: "Export", status: "open", progress: { closed: 0, total: 1 } },
    units: [{ id: "unit-one", title: "API", status: "open" }],
  };
  const request = vi.fn()
    .mockImplementationOnce(() => first)
    .mockResolvedValueOnce(Response.json({ message: "Service unavailable" }, { status: 503 }))
    .mockResolvedValue(Response.json(detail));
  vi.stubGlobal("fetch", request);
  render(<RunProgress run="feature-one" />);
  expect(request).toHaveBeenCalledTimes(1);

  await act(async () => { vi.advanceTimersByTime(45_000); });
  expect(request).toHaveBeenCalledTimes(1);
  await act(async () => { finishFirst(Response.json(detail)); await first; });
  expect(screen.getByText("API")).toBeVisible();
  const lastRead = new Date().toLocaleString();

  hidden = true;
  fireEvent(document, new Event("visibilitychange"));
  await act(async () => { vi.advanceTimersByTime(30_000); });
  expect(request).toHaveBeenCalledTimes(1);

  hidden = false;
  await act(async () => { fireEvent(document, new Event("visibilitychange")); });
  expect(request).toHaveBeenCalledTimes(2);
  expect(screen.getByText(/Showing data last read/)).toHaveTextContent(lastRead);
  expect(screen.getByRole("alert")).toHaveTextContent("Service unavailable");
  expect(screen.getByText("API")).toBeVisible();

  await act(async () => { fireEvent.click(screen.getByRole("button", { name: "Refresh progress" })); });
  expect(request).toHaveBeenCalledTimes(3);
  expect(screen.queryByText(/Showing data last read/)).toBeNull();
  expect(screen.getByText("API")).toBeVisible();
});

it("shows the server's lifecycle stages with the current one marked", async () => {
  const detail = {
    run: { id: "feature-one", kind: "feature", title: "Export", status: "open", progress: { closed: 0, total: 0 } },
    units: [],
    stages: [
      { id: "design", label: "Design", state: "done", detail: "revision 2" },
      { id: "approval", label: "Approval", state: "waiting" },
      { id: "implement", label: "Implement", state: "pending" },
    ],
  };
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(detail)));
  render(<RunProgress run="feature-one" />);
  const stages = await screen.findByRole("list", { name: "Run stages" });
  const items = within(stages).getAllByRole("listitem");
  expect(items).toHaveLength(3);
  expect(items[0]).toHaveTextContent("revision 2");
  expect(items[1]).toHaveAttribute("aria-current", "step");
  expect(items[1]).toHaveTextContent("needs you");
});
