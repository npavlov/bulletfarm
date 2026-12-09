import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { ManualQA } from "./ManualQA";

afterEach(() => vi.unstubAllGlobals());

it("starts QA only after confirming its cost, then lists the running report", async () => {
  const report = { sourceRunId: "demo-1", qaRunId: "demo-qa", headSha: "a".repeat(40), state: "running" };
  let started = false;
  const fetch = vi.fn(async (_url: string, opts?: RequestInit) => {
    if (opts?.method === "POST") { started = true; return Response.json(report); }
    return Response.json({ sourceRunId: "demo-1", reports: started ? [report] : [] });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<ManualQA run="demo-1" title="Export records" />);
  expect(await screen.findByRole("heading", { name: "No QA reports" })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Start AI Manual QA…" }));
  expect(fetch.mock.calls.every(([, opt]) => opt?.method !== "POST")).toBe(true);
  expect(screen.getByRole("dialog", { name: "Start AI Manual QA?" })).toHaveTextContent(/spends tokens/);
  await user.click(screen.getByRole("button", { name: "Start QA" }));
  expect(await screen.findByText("AI Manual QA of Export records started as run demo-qa.")).toBeVisible();
  const reports = await screen.findByRole("region", { name: "QA reports" });
  expect(await within(reports).findByText("Testing")).toHaveAttribute("data-tone", "wait");
  expect(screen.getByRole("button", { name: "Start AI Manual QA…" })).toBeDisabled();
});

it("names a QA run that was recorded but did not start and can abort it", async () => {
  const fetch = vi.fn(async (url: string, opts?: RequestInit) => {
    if (url.endsWith("/qa") && opts?.method === "POST") {
      return Response.json({ error: "qa_unavailable", runId: "demo-qa",
        message: "Run demo-qa was recorded but did not start: QA preview could not start." }, { status: 409 });
    }
    if (url.endsWith("/abort")) return Response.json({ runId: "demo-qa", track: "qa", retainedWorktrees: [], stoppedSessions: [] });
    return Response.json({ sourceRunId: "demo-1", reports: [] });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<ManualQA run="demo-1" title="Export records" />);
  await user.click(await screen.findByRole("button", { name: "Start AI Manual QA…" }));
  await user.click(screen.getByRole("button", { name: "Start QA" }));
  const dialog = screen.getByRole("dialog", { name: "Start AI Manual QA?" });
  expect(await within(dialog).findByRole("alert")).toHaveTextContent("Run demo-qa was recorded but did not start: QA preview could not start. Retry reuses it; abort discards it.");
  expect(within(dialog).getByRole("button", { name: "Retry QA" })).toBeVisible();
  await user.click(within(dialog).getByRole("button", { name: "Abort run" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-qa/abort", expect.objectContaining({ method: "POST" }));
  expect(await screen.findByText("Manual QA run demo-qa was aborted. Nothing else was started.")).toBeVisible();
});

it("sends the failed criteria, revision and observations to the source run's rework after showing the note", async () => {
  const fetch = vi.fn(async (url: string, options?: RequestInit) => {
    if (url.endsWith("/rework") && options?.method === "POST") return Response.json({ state: "rework" });
    return Response.json({ sourceRunId: "demo-1", reports: [{ qaRunId: "demo-qa", headSha: "a".repeat(40),
      sourceRunId: "demo-1", state: "done", criteria: [
        { scenario_id: "shows-help", criterion: "Shows help", result: "pass", action: "GET /help", evidence: "Help was displayed." },
        { scenario_id: "saves-item", criterion: "Saves the item", result: "fail", action: "GET /item", evidence: "Response was empty." },
      ] }] });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<ManualQA run="demo-1" title="Export records" />);
  const results = await screen.findByRole("region", { name: "QA acceptance results" });
  // Failed criteria come first.
  expect(within(results).getAllByRole("row")[1]).toHaveTextContent("Saves the item");
  await user.click(screen.getByRole("button", { name: "Send failed criteria to rework…" }));
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/rework"))).toBe(false);
  expect(screen.getByRole("region", { name: "Rework note" })).toHaveTextContent("Response was empty.");
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  const call = fetch.mock.calls.find(([url]) => url.endsWith("/rework"));
  expect(call?.[0]).toBe("/api/v1/runs/demo-1/rework");
  const note = JSON.parse(String(call?.[1]?.body)).note;
  expect(note).toContain("demo-qa");
  expect(note).toContain("Response was empty.");
  expect(note).not.toContain("Shows help");
  expect(await screen.findByText("Failed criteria sent to rework for Export records.")).toBeVisible();
});

it("shows the validated plan, driver and automatic source on feature history", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ sourceRunId: "demo-1", reports: [{
    sourceRunId: "demo-1", qaRunId: "demo-qa", headSha: "a".repeat(40), state: "done",
    automationName: "qa-widgets", changeNumber: 7, changeUrl: "https://github.com/example/widgets/pull/7",
    plan: [{ id: "keyboard-save", criterion: "Saves from the keyboard", driver: "browser", action: "Focus Save and press Enter", expected: "Saved is shown" }],
    criteria: [{ scenario_id: "keyboard-save", criterion: "Saves from the keyboard", result: "pass", action: "Focus Save and press Enter", evidence: "Saved was shown", interaction_ids: ["1234567890abcdef12345678"] }],
  }] })));
  renderWithToasts(<ManualQA run="demo-1" />);
  expect((await screen.findAllByText("qa-widgets")).length).toBeGreaterThan(0);
  expect(screen.getByRole("link", { name: /Open pull or merge request/ })).toHaveAttribute("href", "https://github.com/example/widgets/pull/7");
  expect(screen.getByRole("table", { name: "QA test plan" })).toHaveTextContent("keyboard-save");
  expect(screen.getByRole("table", { name: "QA acceptance results" })).toHaveTextContent("browser");
  expect(screen.getByRole("table", { name: "QA reports" })).toHaveTextContent("1 passed · 0 failed");
});

it("says a finished QA run of the same revision was closed when a start replaces it", async () => {
  const report = { sourceRunId: "demo-1", qaRunId: "demo-qa2", headSha: "a".repeat(40), state: "running", closedQaRunId: "demo-qa1" };
  vi.stubGlobal("fetch", vi.fn(async (_url: string, opts?: RequestInit) => opts?.method === "POST"
    ? Response.json(report) : Response.json({ sourceRunId: "demo-1", reports: [] })));
  const user = userEvent.setup();
  renderWithToasts(<ManualQA run="demo-1" title="Export records" />);
  await user.click(await screen.findByRole("button", { name: "Start AI Manual QA…" }));
  await user.click(screen.getByRole("button", { name: "Start QA" }));
  expect(await screen.findByText(
    "AI Manual QA of Export records started as run demo-qa2. Finished QA run demo-qa1 of the same revision was closed first.")).toBeVisible();
});

it("lists a report whose record is incomplete, naming the problem on that report only", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ sourceRunId: "demo-1", reports: [
    { sourceRunId: "demo-1", qaRunId: "demo-new", headSha: "a".repeat(40), state: "done", summary: "All criteria passed.", criteria: [] },
    { sourceRunId: "demo-1", qaRunId: "demo-old", headSha: "", state: "unknown",
      recordProblem: "The record of QA run demo-old is incomplete: its QA state \"passed\" (bf.qa_state) is not a known state." },
  ] })));
  const user = userEvent.setup();
  renderWithToasts(<ManualQA run="demo-1" />);
  const reports = await screen.findByRole("table", { name: "QA reports" });
  const old = within(reports).getByRole("link", { name: "demo-old" }).closest("tr") as HTMLElement;
  expect(within(old).getByText("Unknown state")).toBeVisible();
  expect(old).toHaveTextContent("Not recorded");
  expect(screen.queryByText(/is incomplete/)).toBeNull();
  await user.click(within(old).getByRole("button", { name: "Show" }));
  expect(screen.getByText(/The record of QA run demo-old is incomplete: its QA state "passed"/)).toBeVisible();
});
