import { screen } from "@testing-library/react";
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
