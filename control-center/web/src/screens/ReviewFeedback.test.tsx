import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { ReviewFeedback } from "./ReviewFeedback";

afterEach(() => vi.unstubAllGlobals());

it("reads on request and schedules exactly the chosen feedback against the previewed snapshot", async () => {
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
  render(<ReviewFeedback run="demo-4" onStarted={started} />);
  expect(fetch).not.toHaveBeenCalled();
  await user.click(screen.getByRole("button", { name: "Read review comments" }));
  const apply = screen.getByRole("button", { name: "Address selected comments" });
  expect(apply).toBeDisabled();
  await user.click(screen.getByRole("checkbox", { name: "Preserve empty results." }));
  await user.click(apply);
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/runs/demo-4/review-feedback", expect.objectContaining({
    method: "POST", body: JSON.stringify({ snapshot: "a".repeat(64), comments: ["gitlab-note:1"] }),
  }));
  expect(started).toHaveBeenCalledOnce();
});
