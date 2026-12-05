import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { ReviewHistory } from "./ReviewHistory";

afterEach(() => vi.unstubAllGlobals());

it("shows Unknown for a missing or invalid review timestamp", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => ({ ok: true, json: async () => ({ hasMore: false, reviews: [
    { id: "one", orderName: "review-demo", repository: "example/widget", changeNumber: 7, forge: "github", verdict: "pass", lanes: [], findingsCount: 0, posted: false, reviewedAt: "not-a-date" },
  ] }) })));
  render(<ReviewHistory />);
  expect(await screen.findByText("Unknown")).toBeVisible();
  expect(screen.queryByText("Invalid Date")).toBeNull();
});

it("shows a completed review, measured usage and the next page", async () => {
  const fetch = vi.fn(async (url: string) => ({ ok: true, json: async () => url.endsWith("offset=0") ? {
    hasMore: true, reviews: [{ id: "one", orderName: "review-demo", repository: "example/widget", changeNumber: 7, forge: "gitlab",
      url: "https://code.example.net/example/widget/-/merge_requests/7", verdict: "pass", lanes: ["tests", "correctness"], findingsCount: 2,
      posted: true, tokens: 32, costMicrousd: 12_000 }],
  } : { hasMore: false, reviews: [] } }));
  vi.stubGlobal("fetch", fetch);
  render(<ReviewHistory />);
  expect(await screen.findByRole("link", { name: /example\/widget !7/ })).toHaveAttribute("href", "https://code.example.net/example/widget/-/merge_requests/7");
  expect(screen.getByText("tests, correctness")).toBeVisible();
  expect(screen.getByText("Posted")).toBeVisible();
  expect(screen.getByText("32")).toBeVisible();
  expect(screen.getByText("$0.012")).toBeVisible();
  await userEvent.click(screen.getByRole("button", { name: "Next reviews" }));
  expect(await screen.findByText("No completed reviews.")).toBeVisible();
  expect(fetch.mock.calls.at(-1)?.[0]).toContain("offset=50");
  await userEvent.click(screen.getByRole("button", { name: "Previous reviews" }));
  expect(await screen.findByText("tests, correctness")).toBeVisible();
});
