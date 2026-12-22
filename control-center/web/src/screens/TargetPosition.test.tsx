import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../test/a11y";
import { renderWithToasts } from "../test/render";
import { RunDetail } from "./RunDetail";
import type { UpdateStatus } from "./updateStatus";

const head = "a".repeat(40);
const run = { id: "demo-1", kind: "feature", title: "Feature: export", status: "closed", owned: true, progress: { closed: 1, total: 1 },
  source: "specs/export", publishedHead: head, nextAction: { state: "completed", currentStep: "Draft" } };
const detail = { run, units: [], flow: "direct", phase: "draft", proposalUrl: "https://github.com/example-org/widgets/pull/7", publishedHead: head };
const passed = { runId: "demo-1", readAt: new Date().toISOString(), headSha: head, checksState: "passed", checks: [] };
const behind: UpdateStatus = { runId: "demo-1", target: "main", targetCommit: "c".repeat(40), behind: 3, verifiedBase: "b".repeat(40),
  sameFileCount: 3, sameFiles: ["src/errors.txt", "src/export.txt"], worktree: true, changeState: "open",
  update: { available: true }, localBuild: { available: true } };

afterEach(() => {
  vi.unstubAllGlobals();
  window.history.replaceState(null, "", "/");
});

function stub(status: UpdateStatus) {
  const fetch = vi.fn(async (...[url]: [url: string, init?: RequestInit]) => Response.json(
    url.includes("/checks") ? passed : url.endsWith("/questions") ? { questions: [] } : url.endsWith("/update") ? status : detail));
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

it("says beside the verification that it belongs to an older base, names the shared files and offers the update", async () => {
  const user = userEvent.setup();
  const fetch = stub(behind);
  const { container } = renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  expect(await screen.findByText("3 commits behind main")).toBeVisible();
  expect(screen.getByText("bbbbbbb")).toBeVisible();
  expect(screen.getByText("src/errors.txt")).toBeVisible();
  expect(screen.getByText("and 1 more")).toBeVisible();
  expect(screen.getByText(/belong to the older base/)).toBeVisible();
  expect(screen.getByText(/It was verified on an older main, which has moved 3 commits since, in 3 of the same files\./)).toBeVisible();
  await expectNoA11yViolations(container);
  await user.click(screen.getByRole("button", { name: "Update and verify again…" }));
  expect(within(screen.getByRole("dialog", { name: "Update from main?" })).getByText(/3 commits behind main/)).toBeVisible();
  // Nothing is merged until the operator confirms.
  expect(fetch.mock.calls.some(([, init]) => init?.method === "POST")).toBe(false);
});

it("shows an unread target as unknown with the reason, never as up to date", async () => {
  stub({ ...behind, behind: undefined, sameFileCount: undefined, sameFiles: undefined, behindUnknown: "main could not be fetched from origin: no route",
    update: { available: false, reason: "main could not be fetched from origin: no route" } });
  renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  expect(await screen.findByText("Whether main has moved since this run was verified is unknown.")).toBeVisible();
  expect(screen.queryByText(/Up to date/)).toBeNull();
  expect(screen.queryByRole("button", { name: "Update and verify again…" })).toBeNull();
});

it("stays quiet when nothing moved, and when the change has merged", async () => {
  stub({ ...behind, behind: 0, sameFileCount: undefined, sameFiles: undefined, update: { available: false, reason: "it already contains the latest main" } });
  const { unmount } = renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  expect(await screen.findByText("Up to date with main")).toBeVisible();
  expect(screen.queryByText(/older base|older main/)).toBeNull();
  unmount();
  stub({ runId: "demo-1", target: "main", worktree: true, changeState: "merged", update: { available: false, reason: "its change is already merged" }, localBuild: { available: false } });
  renderWithToasts(<RunDetail id="demo-1" view="verification" />);
  expect(await screen.findByText("Checks on the published change")).toBeVisible();
  await waitFor(() => expect(screen.queryByText("Target branch")).toBeNull());
});
