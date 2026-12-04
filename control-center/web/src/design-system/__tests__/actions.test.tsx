import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Button, IconButton } from "..";

describe("Button", () => {
  it("renders every tone and size, and clicks", async () => {
    const onClick = vi.fn();
    render(
      <>
        <Button tone="primary" size="lg" onClick={onClick}>
          Approve plan
        </Button>
        <Button>Open worktree</Button>
        <Button tone="danger" size="sm">
          Abort run
        </Button>
        <Button tone="ghost">Details</Button>
      </>,
    );
    const approve = screen.getByRole("button", { name: "Approve plan" });
    expect(approve).toHaveAttribute("data-tone", "primary");
    expect(approve).toHaveAttribute("data-size", "lg");
    expect(approve).toHaveAttribute("type", "button");
    expect(screen.getByRole("button", { name: "Open worktree" })).toHaveAttribute("data-tone", "secondary");
    await userEvent.click(approve);
    expect(onClick).toHaveBeenCalledOnce();
  });

  it("blocks a second click while loading and says it is busy", async () => {
    const onClick = vi.fn();
    render(
      <Button tone="primary" loading onClick={onClick}>
        Dispatching
      </Button>,
    );
    const button = screen.getByRole("button", { name: "Dispatching" });
    expect(button).toBeDisabled();
    expect(button).toHaveAttribute("aria-busy", "true");
    await userEvent.click(button);
    expect(onClick).not.toHaveBeenCalled();
  });

  it("can be disabled", () => {
    render(<Button disabled>Approve plan</Button>);
    expect(screen.getByRole("button", { name: "Approve plan" })).toBeDisabled();
  });

  it("is reachable and pressed with the keyboard", async () => {
    const onClick = vi.fn();
    render(<Button onClick={onClick}>Retry gate</Button>);
    await userEvent.tab();
    expect(screen.getByRole("button", { name: "Retry gate" })).toHaveFocus();
    await userEvent.keyboard("{Enter}");
    await userEvent.keyboard(" ");
    expect(onClick).toHaveBeenCalledTimes(2);
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <Button tone="primary" icon="plus">
          Dispatch spec
        </Button>
        <Button loading>Saving</Button>
        <Button disabled>Approve</Button>
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("IconButton", () => {
  it("is named by its label", async () => {
    const onClick = vi.fn();
    render(<IconButton label="Copy run id" icon="copy" onClick={onClick} />);
    const button = screen.getByRole("button", { name: "Copy run id" });
    expect(button).toHaveAttribute("data-shape", "square");
    await userEvent.click(button);
    expect(onClick).toHaveBeenCalledOnce();
  });

  it("shows loading and disabled", () => {
    render(
      <>
        <IconButton label="Refresh" icon="more" loading />
        <IconButton label="Remove" icon="close" disabled />
      </>,
    );
    expect(screen.getByRole("button", { name: "Refresh" })).toHaveAttribute("aria-busy", "true");
    expect(screen.getByRole("button", { name: "Remove" })).toBeDisabled();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <IconButton label="Add order" icon="plus" tone="primary" />
        <IconButton label="Close" icon="close" tone="ghost" size="sm" />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});
