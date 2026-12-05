import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { RunTypeCard } from "..";

const props = {
  kind: "feature" as const,
  description: "Plan and implement one specification.",
  result: "A reviewed draft pull or merge request.",
};

it("selects a run type by click, Enter, or Space", async () => {
  const user = userEvent.setup();
  const onSelect = vi.fn();
  const { rerender } = render(<RunTypeCard {...props} onSelect={onSelect} />);
  const card = screen.getByRole("button", { name: /Feature/ });
  expect(card).toHaveAttribute("aria-pressed", "false");
  await user.click(card);
  expect(onSelect).toHaveBeenCalledTimes(1);
  rerender(<RunTypeCard {...props} selected onSelect={onSelect} />);
  expect(card).toHaveAttribute("aria-pressed", "true");
  expect(screen.getByText("Selected")).toBeVisible();
  await user.keyboard("{Enter}");
  await user.keyboard(" ");
  expect(onSelect).toHaveBeenCalledTimes(3);
});

it("does not select while disabled", async () => {
  const onSelect = vi.fn();
  render(<RunTypeCard {...props} disabled onSelect={onSelect} />);
  const card = screen.getByRole("button", { name: /Feature/ });
  expect(card).toBeDisabled();
  await userEvent.click(card);
  expect(onSelect).not.toHaveBeenCalled();
});

it("has no accessibility violations in either selection state", async () => {
  const { container, rerender } = render(<RunTypeCard {...props} />);
  await expectNoA11yViolations(container);
  rerender(<RunTypeCard {...props} selected />);
  await expectNoA11yViolations(container);
});
