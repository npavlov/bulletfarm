import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { ReviewFeedback } from "./ReviewFeedback";

afterEach(() => vi.unstubAllGlobals());

it("reads comments when opened and schedules exactly the chosen ones after confirming", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn().mockResolvedValueOnce(Response.json({
    snapshot: "a".repeat(64), changeUrl: "https://example.invalid/change/4", headSha: "b".repeat(40),
    comments: [
      { id: "gitlab-note:1", author: "River", body: "Preserve empty results.", path: "src/search", line: 42 },
      { id: "gitlab-note:2", author: "Leaf", body: "Explain the heading." },
    ],
  })).mockResolvedValueOnce(Response.json({ phase: "planning" }));
  vi.stubGlobal("fetch", fetch);
  const started = vi.fn();
  renderWithToasts(<ReviewFeedback run="demo-4" title="Search" onStarted={started} />);
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-4/review-feedback", expect.anything());
  const apply = await screen.findByRole("button", { name: "Address selected comments…" });
  expect(apply).toBeDisabled();
  expect(screen.getByText("bbbbbbb")).toBeVisible();
  await user.click(screen.getByRole("checkbox", { name: "Preserve empty results." }));
  await user.click(apply);
  expect(fetch).toHaveBeenCalledTimes(1);
  expect(screen.getByRole("dialog", { name: "Address comments?" })).toHaveTextContent("Preserve empty results.");
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/runs/demo-4/review-feedback", expect.objectContaining({
    method: "POST", body: JSON.stringify({ snapshot: "a".repeat(64), comments: ["gitlab-note:1"] }),
  }));
  expect(started).toHaveBeenCalledOnce();
  expect(await screen.findByText("One comment sent to rework for Search.")).toBeVisible();
});

it("reads the comments again when one changed since the read, and keeps the choices still there", async () => {
  const user = userEvent.setup();
  const feedback = (snapshot: string, comments: object[]) => Response.json({
    snapshot: snapshot.repeat(64), changeUrl: "https://example.invalid/change/4", headSha: "b".repeat(40), comments });
  const kept = { id: "gitlab-note:1", author: "River", body: "Preserve empty results." };
  const fetch = vi.fn()
    .mockResolvedValueOnce(feedback("a", [kept, { id: "gitlab-note:2", author: "Leaf", body: "Explain the heading." }]))
    .mockResolvedValueOnce(Response.json({ error: "invalid_feedback",
      message: "Could not send the selected feedback to rework: review feedback changed; read it again before applying." }, { status: 409 }))
    .mockResolvedValueOnce(feedback("c", [kept, { id: "gitlab-note:3", author: "Leaf", body: "Rename the heading." }]))
    .mockResolvedValueOnce(Response.json({ phase: "implementing" }));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<ReviewFeedback run="demo-4" title="Search" onStarted={() => undefined} />);
  await user.click(await screen.findByRole("checkbox", { name: "Preserve empty results." }));
  await user.click(screen.getByRole("checkbox", { name: "Explain the heading." }));
  await user.click(screen.getByRole("button", { name: "Address selected comments…" }));
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  const dialog = screen.getByRole("dialog", { name: "Address comments?" });
  expect(await within(dialog).findByText(/review feedback changed/)).toBeVisible();
  await user.click(within(dialog).getByRole("button", { name: "Read comments again" }));
  expect(await screen.findByRole("checkbox", { name: "Rename the heading." })).not.toBeChecked();
  expect(screen.getByRole("checkbox", { name: "Preserve empty results." })).toBeChecked();
  expect(screen.queryByRole("dialog")).toBeNull();
  await user.click(screen.getByRole("button", { name: "Address selected comments…" }));
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/runs/demo-4/review-feedback", expect.objectContaining({
    body: JSON.stringify({ snapshot: "c".repeat(64), comments: ["gitlab-note:1"] }),
  }));
});
