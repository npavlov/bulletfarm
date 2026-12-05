import { render, screen } from "@testing-library/react";
import { expect, it } from "vitest";
import { ReviewPauseBanners } from "./ReviewPauseBanners";

it("shows the recorded failure and resume action for an automatically paused watch", () => {
  render(<ReviewPauseBanners orders={[
    { name: "review-demo", forge:"github", host:"github.com", repository:"example/widgets", enabled:false, pauseReason:"3 consecutive review failures" },
  ]} />);
  expect(screen.getByRole("alert")).toHaveTextContent("3 consecutive review failures");
  expect(screen.getByRole("alert")).toHaveTextContent("bulletfarm order enable review-demo");
  expect(screen.getByRole("link", { name: "Open automation" })).toHaveAttribute("href", "#/automatizations/code-review");
});
