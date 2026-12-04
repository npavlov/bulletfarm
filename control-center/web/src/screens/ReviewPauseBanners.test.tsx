import { render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { ReviewPauseBanners } from "./ReviewPauseBanners";

afterEach(() => vi.unstubAllGlobals());

it("shows the failure and resume action only for an automatically paused watch", async () => {
  vi.stubGlobal("fetch", vi.fn().mockResolvedValue({
    ok: true,
    json: async () => ({ orders: [
      { name: "review-demo", host: "github.com", repository: "example/widgets", enabled: false, pauseReason: "3 consecutive review failures" },
      { name: "review-manual", host: "gitlab.com", repository: "example/manual", enabled: false },
    ] }),
  }));
  render(<ReviewPauseBanners />);
  const banner = await screen.findByRole("alert");
  expect(banner).toHaveTextContent("3 consecutive review failures");
  expect(banner).toHaveTextContent("bulletfarm order enable review-demo");
  expect(screen.queryByText(/example\/manual/)).toBeNull();
});
