import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { ReviewPauseBanners } from "./ReviewPauseBanners";

afterEach(() => vi.unstubAllGlobals());

const paused = { name: "review-demo", forge: "github" as const, host: "github.com", repository: "example/widgets", enabled: false, pauseReason: "3 consecutive review failures" };

it("names one paused automation, resumes it after confirmation and keeps the CLI command behind a disclosure", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async () => new Response(null, { status: 204 }));
  vi.stubGlobal("fetch", request);
  const onResumed = vi.fn();
  render(<ReviewPauseBanners orders={[paused]} onResumed={onResumed} />);
  const banner = screen.getByRole("alert");
  expect(banner).toHaveTextContent("Code Review for github.com/example/widgets is paused after 3 consecutive review failures.");
  expect(within(banner).getByRole("link", { name: "Open automations" })).toHaveAttribute("href", "#/automations/rules?state=paused");
  await user.click(within(banner).getByText("CLI equivalent"));
  expect(within(banner).getByText("bulletfarm order enable review-demo")).toBeVisible();
  await user.click(within(banner).getByRole("button", { name: "Resume…" }));
  const dialog = screen.getByRole("dialog");
  expect(dialog).toHaveTextContent(/reviews up to 5 eligible pull requests in github\.com\/example\/widgets, spends tokens, and records its findings without posting them/);
  expect(request).not.toHaveBeenCalled();
  await user.click(within(dialog).getByRole("button", { name: "Enable automation" }));
  expect(request).toHaveBeenCalledWith("/api/v1/review-orders/review-demo/enabled", expect.objectContaining({ method: "PUT", body: '{"enabled":true}' }));
  expect(await screen.findByText("Code Review for github.com/example/widgets enabled.")).toBeVisible();
  expect(onResumed).toHaveBeenCalled();
});

it("counts several paused automations in one banner", () => {
  render(<ReviewPauseBanners orders={[paused, { ...paused, name: "review-other", repository: "example/other" }]} />);
  expect(screen.getAllByRole("alert")).toHaveLength(1);
  expect(screen.getByRole("alert")).toHaveTextContent("2 Code Review automations are paused after repeated failures.");
});

it("shows nothing when no automation is paused", () => {
  render(<ReviewPauseBanners orders={[]} />);
  expect(screen.queryByRole("alert")).toBeNull();
});
