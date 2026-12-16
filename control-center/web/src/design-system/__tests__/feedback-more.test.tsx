import { act, fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Button } from "../Button";
import { Dialog } from "../Dialog";
import { IconButton } from "../IconButton";
import { LogView } from "../LogView";
import { Skeleton } from "../Skeleton";
import { Tooltip } from "../Tooltip";

afterEach(() => {
  vi.useRealTimers();
});

describe("Tooltip", () => {
  it("describes its trigger, and the description exists while closed", () => {
    render(
      <Tooltip content="Copies the run id to the clipboard">
        <IconButton label="Copy run id" icon="copy" />
      </Tooltip>,
    );
    const button = screen.getByRole("button", { name: "Copy run id" });
    const tip = screen.getByRole("tooltip", { hidden: true });
    expect(tip).not.toBeVisible();
    expect(button).toHaveAttribute("aria-describedby", tip.id);
    expect(button).toHaveAccessibleDescription("Copies the run id to the clipboard");
  });

  it("keeps an aria-describedby the trigger already had", () => {
    render(
      <>
        <span id="extra">Extra</span>
        <Tooltip content="More">
          <Button aria-describedby="extra">Open</Button>
        </Tooltip>
      </>,
    );
    const button = screen.getByRole("button", { name: "Open" });
    expect(button.getAttribute("aria-describedby")).toMatch(/^extra /);
  });

  it("shows on keyboard focus, hides on blur, and Escape hides it", async () => {
    const onFocus = vi.fn();
    render(
      <>
        <Tooltip content="Starts the gate again" placement="bottom">
          <Button onFocus={onFocus}>Retry gate</Button>
        </Tooltip>
        <Button>Next</Button>
      </>,
    );
    await userEvent.tab();
    const tip = screen.getByRole("tooltip");
    expect(tip).toBeVisible();
    expect(tip).toHaveAttribute("data-placement", "bottom");
    expect(onFocus).toHaveBeenCalledOnce();
    await userEvent.keyboard("{Escape}");
    expect(screen.getByRole("tooltip", { hidden: true })).not.toBeVisible();
    await userEvent.tab({ shift: true });
    await userEvent.tab();
    await userEvent.tab();
    expect(screen.getByRole("button", { name: "Next" })).toHaveFocus();
    expect(screen.getByRole("tooltip", { hidden: true })).not.toBeVisible();
  });

  it("shows after a delay on hover and hides on mouse leave", () => {
    vi.useFakeTimers();
    render(
      <Tooltip content="Ends the run">
        <Button>Abort</Button>
      </Tooltip>,
    );
    const button = screen.getByRole("button", { name: "Abort" });
    fireEvent.mouseEnter(button.parentElement as HTMLElement);
    expect(screen.getByRole("tooltip", { hidden: true })).not.toBeVisible();
    act(() => {
      vi.advanceTimersByTime(500);
    });
    expect(screen.getByRole("tooltip")).toBeVisible();
    fireEvent.mouseLeave(button.parentElement as HTMLElement);
    expect(screen.getByRole("tooltip", { hidden: true })).not.toBeVisible();
  });

  it("hides on Escape after hover, even without focus", () => {
    vi.useFakeTimers();
    render(
      <Tooltip content="Ends the run">
        <Button>Abort</Button>
      </Tooltip>,
    );
    fireEvent.mouseEnter(screen.getByRole("button", { name: "Abort" }).parentElement as HTMLElement);
    act(() => {
      vi.advanceTimersByTime(500);
    });
    expect(screen.getByRole("tooltip")).toBeVisible();
    fireEvent.keyDown(document.body, { key: "Escape" });
    expect(screen.getByRole("tooltip", { hidden: true })).not.toBeVisible();
  });

  it("takes Escape only while open, so a dialog underneath still closes", () => {
    const outer = vi.fn();
    render(
      // eslint-disable-next-line jsx-a11y/no-static-element-interactions
      <div onKeyDown={(event) => event.key === "Escape" && outer()}>
        <Tooltip content="Saves the order">
          <Button>Save</Button>
        </Tooltip>
      </div>,
    );
    const button = screen.getByRole("button", { name: "Save" });
    act(() => button.focus());
    expect(screen.getByRole("tooltip")).toBeVisible();
    fireEvent.keyDown(button, { key: "Escape" });
    expect(outer).not.toHaveBeenCalled();
    fireEvent.keyDown(button, { key: "Escape" });
    expect(outer).toHaveBeenCalledOnce();
  });

  it("has no accessibility violations, open and closed", async () => {
    const { container } = render(
      <Tooltip content="Copies the run id">
        <IconButton label="Copy run id" icon="copy" />
      </Tooltip>,
    );
    await expectNoA11yViolations(container);
    act(() => screen.getByRole("button").focus());
    await expectNoA11yViolations(container);
  });

  it("works inside a dialog", async () => {
    function Harness() {
      const [open, setOpen] = useState(true);
      return (
        <Dialog open={open} title="EDIT ORDER" onClose={() => setOpen(false)}>
          <Tooltip content="Watches only pull requests from these authors">
            <Button>Authors</Button>
          </Tooltip>
        </Dialog>
      );
    }
    const { container } = render(<Harness />);
    await expectNoA11yViolations(container);
  });
});

describe("Skeleton", () => {
  it("is a busy status named by its label, with hidden shapes", () => {
    const { container } = render(<Skeleton label="Loading runs" lines={4} />);
    const status = screen.getByRole("status");
    expect(status).toHaveTextContent("Loading runs");
    expect(status).toHaveAttribute("aria-busy", "true");
    expect(status).toHaveAttribute("data-variant", "line");
    const shapes = container.querySelector("[aria-hidden='true']");
    expect(shapes?.children).toHaveLength(4);
    expect(shapes?.lastElementChild).toHaveAttribute("data-shape", "last");
  });

  it("draws cards and table rows × columns", () => {
    const { container, rerender } = render(<Skeleton label="Loading runs" variant="card" rows={2} />);
    expect(container.querySelectorAll("[data-shape='title']")).toHaveLength(2);
    expect(container.querySelectorAll("[data-shape='pill']")).toHaveLength(2);
    rerender(<Skeleton label="Loading review history" variant="table" rows={3} columns={5} />);
    expect(container.querySelectorAll("[data-shape='cell']")).toHaveLength(15);
    expect(screen.getByRole("status")).toHaveAttribute("data-variant", "table");
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <Skeleton label="Loading runs" />
        <Skeleton label="Loading orders" variant="card" />
        <Skeleton label="Loading usage" variant="table" />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

/** jsdom has no layout: give the scroller a size and a writable scroll position. */
function layOut(node: HTMLElement, { scrollHeight, clientHeight, scrollTop }: Record<string, number>) {
  Object.defineProperty(node, "scrollHeight", { configurable: true, value: scrollHeight });
  Object.defineProperty(node, "clientHeight", { configurable: true, value: clientHeight });
  Object.defineProperty(node, "scrollTop", { configurable: true, writable: true, value: scrollTop });
}

const output = ["$ make test", "ok   storefront/cart   0.41s", "ok   storefront/checkout   0.58s"];

describe("LogView", () => {
  it("is a named log, quiet for screen readers unless asked, reachable by keyboard", async () => {
    const { rerender } = render(<LogView label="Gate output, attempt 2" lines={output} />);
    const log = screen.getByRole("log", { name: "Gate output, attempt 2" });
    expect(log).toHaveAttribute("aria-live", "off");
    await userEvent.tab();
    expect(log).toHaveFocus();
    rerender(<LogView label="Gate output, attempt 2" lines={output} live />);
    expect(log).toHaveAttribute("aria-live", "polite");
  });

  it("numbers lines outside the text, and can leave them out", () => {
    const { rerender } = render(<LogView label="Build" lines={output} />);
    const items = screen.getAllByRole("listitem");
    expect(items).toHaveLength(3);
    const number = items[1]?.querySelector("[aria-hidden='true']");
    expect(number).toHaveTextContent("2");
    expect(screen.getByRole("log")).toHaveAccessibleName("Build");
    rerender(<LogView label="Build" lines={output} lineNumbers={false} />);
    expect(screen.getAllByRole("listitem")[1]?.querySelector("[aria-hidden='true']")).toBeNull();
    expect(screen.getAllByRole("listitem")[1]?.textContent).toBe("ok   storefront/cart   0.41s");
  });

  it("marks error lines with a word as well as a colour", () => {
    render(
      <LogView
        label="Build"
        lines={["compiling", "Error: cannot find module 'cart'", "--- FAIL: TestCheckout", "panic: nil map", "errand ok", "done"]}
      />,
    );
    const items = screen.getAllByRole("listitem");
    expect(items.map((li) => li.getAttribute("data-level"))).toEqual([null, "error", "error", "error", null, null]);
    expect(items[1]).toHaveTextContent("error: Error: cannot find module 'cart'");
    expect(items[0]).not.toHaveTextContent("error:");
  });

  it("does not mark a clean summary as an error", () => {
    render(<LogView label="Build" lines={["lint: 0 errors, 0 warnings", "tests: no failures", "tests: 2 failed"]} />);
    const items = screen.getAllByRole("listitem");
    expect(items.map((li) => li.getAttribute("data-level"))).toEqual([null, null, "error"]);
  });

  it("wraps on request and says when it is empty", () => {
    const { rerender } = render(<LogView label="Build" lines={[]} empty="No output yet." />);
    expect(screen.getByRole("log")).toHaveTextContent("No output yet.");
    expect(screen.queryByRole("list")).not.toBeInTheDocument();
    rerender(<LogView label="Build" lines={output} wrap />);
    expect(screen.getByRole("log")).toHaveAttribute("data-wrap", "true");
  });

  it("shows that output is still arriving", () => {
    render(<LogView label="Build" lines={output} streaming />);
    expect(screen.getByRole("status")).toHaveTextContent("Receiving output");
  });

  it("follows new lines while at the bottom, stops when scrolled up, and jumps back", async () => {
    const { rerender } = render(<LogView label="Build" lines={output} />);
    const log = screen.getByRole("log");

    // At the bottom: a new line keeps the newest in view.
    layOut(log, { scrollHeight: 1000, clientHeight: 200, scrollTop: 800 });
    fireEvent.scroll(log);
    layOut(log, { scrollHeight: 1100, clientHeight: 200, scrollTop: 800 });
    rerender(<LogView label="Build" lines={[...output, "ok   storefront/search   0.22s"]} />);
    expect(log.scrollTop).toBe(1100);
    expect(screen.queryByRole("button", { name: "Jump to latest" })).not.toBeInTheDocument();

    // Scrolled up: new lines leave the position alone, and the jump button appears.
    layOut(log, { scrollHeight: 1100, clientHeight: 200, scrollTop: 300 });
    fireEvent.scroll(log);
    layOut(log, { scrollHeight: 1200, clientHeight: 200, scrollTop: 300 });
    rerender(<LogView label="Build" lines={[...output, "a", "b"]} />);
    expect(log.scrollTop).toBe(300);
    const jump = screen.getByRole("button", { name: "Jump to latest" });

    // Jump: back to the bottom, following again, focus kept in the log.
    await userEvent.click(jump);
    expect(log.scrollTop).toBe(1200);
    expect(log).toHaveFocus();
    expect(screen.queryByRole("button", { name: "Jump to latest" })).not.toBeInTheDocument();
    layOut(log, { scrollHeight: 1300, clientHeight: 200, scrollTop: 1200 });
    rerender(<LogView label="Build" lines={[...output, "a", "b", "c"]} />);
    expect(log.scrollTop).toBe(1300);
  });

  it("does not follow when follow is off", () => {
    const { rerender } = render(<LogView label="Build" lines={output} follow={false} />);
    const log = screen.getByRole("log");
    layOut(log, { scrollHeight: 1000, clientHeight: 200, scrollTop: 0 });
    rerender(<LogView label="Build" lines={[...output, "more"]} follow={false} />);
    expect(log.scrollTop).toBe(0);
    fireEvent.scroll(log);
    expect(screen.queryByRole("button", { name: "Jump to latest" })).not.toBeInTheDocument();
  });

  it("renders 5,000 lines", () => {
    const many = Array.from({ length: 5000 }, (_, i) => `line ${i + 1}: step ok`);
    const { container } = render(<LogView label="Long build" lines={many} />);
    // Role queries compute accessibility for every node, which takes seconds here.
    expect(container.querySelectorAll("li")).toHaveLength(5000);
    expect(screen.getByRole("list")).toHaveAttribute("data-digits", "4");
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <LogView label="Gate output" lines={[...output, "FAIL storefront/search"]} streaming />
        <LogView label="Empty log" lines={[]} />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});
