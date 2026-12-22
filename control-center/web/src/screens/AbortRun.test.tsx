import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { AbortRun, AbortRunDialog } from "./AbortRun";

afterEach(() => vi.unstubAllGlobals());

it("names the run, aborts only on confirmation and reports retained worktrees in a toast", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({ runId: "demo-1", track: "pipeline", stoppedSessions: [], retainedWorktrees: ["/trees/unit-a"], keptBranches: ["bulletfarm/unit-demo-1/api"] }));
  vi.stubGlobal("fetch", fetch);
  const onAborted = vi.fn();
  const onClose = vi.fn();
  renderWithToasts(<AbortRunDialog id="demo-1" title="Export records" onClose={onClose} onAborted={onAborted} />);
  const dialog = screen.getByRole("dialog", { name: "Abort this run?" });
  expect(dialog).toHaveTextContent("Abort Export records?");
  expect(dialog).toHaveTextContent(/are kept/);
  expect(screen.getByRole("button", { name: "Cancel" })).toHaveFocus();
  expect(fetch).not.toHaveBeenCalled();
  await user.click(screen.getByRole("button", { name: "Abort run" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/abort", { method: "POST" });
  expect(onAborted).toHaveBeenCalledOnce();
  expect(onClose).toHaveBeenCalledOnce();
  expect(await screen.findByText(/Aborted Export records\. Retained worktrees: \/trees\/unit-a\. Kept branches .* not on origin: bulletfarm\/unit-demo-1\/api\./)).toBeVisible();
});

it("says that an aborted rework returned the run to its published revision, and where the work is", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runId: "demo-1", track: "pipeline", stoppedSessions: [], abortedRound: "rework 1",
    publishedHead: "a".repeat(40), savedBranches: ["bulletfarm/aborted/demo-1/rework-1/run"], retainedWorktrees: ["/trees/run"],
    retainedReasons: ["local files remain at /trees/run: notes.txt"] })));
  renderWithToasts(<AbortRunDialog id="demo-1" title="Export records" onClose={() => {}} />);
  await user.click(screen.getByRole("button", { name: "Abort run" }));
  expect(await screen.findByText(/Aborted rework 1 of Export records\. The run is finished again .*bulletfarm\/aborted\/demo-1\/rework-1\/run.*Reasons: .*notes\.txt/)).toBeVisible();
});

it("says that a run which had already published its change is finished, not aborted", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ runId: "demo-1", track: "pipeline", stoppedSessions: [], alreadyPublished: true,
    proposalUrl: "https://example.invalid/pull/7", publishedHead: "a".repeat(40), savedBranches: [], retainedWorktrees: [] })));
  renderWithToasts(<AbortRunDialog id="demo-1" title="Export records" onClose={() => {}} />);
  await user.click(screen.getByRole("button", { name: "Abort run" }));
  expect(await screen.findByText("Export records had already published its change. It is finished, not aborted.")).toBeVisible();
});

it("keeps the dialog open with the server's reason when the abort fails", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ message: "The run is already closed." }, { status: 409 })));
  const onClose = vi.fn();
  renderWithToasts(<AbortRunDialog id="demo-1" title="Export records" onClose={onClose} />);
  await user.click(screen.getByRole("button", { name: "Abort run" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("The run is already closed.");
  expect(onClose).not.toHaveBeenCalled();
});

it("offers a confirmed abort button to screens outside the run view", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({ runId: "demo-2", track: "review", stoppedSessions: [], retainedWorktrees: [] }));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<AbortRun id="demo-2" />);
  await user.click(screen.getByRole("button", { name: "Abort demo-2…" }));
  expect(fetch).not.toHaveBeenCalled();
  await user.click(screen.getByRole("button", { name: "Abort run" }));
  expect(fetch).toHaveBeenCalledOnce();
  expect(screen.queryByRole("button", { name: "Abort demo-2…" })).toBeNull();
});
