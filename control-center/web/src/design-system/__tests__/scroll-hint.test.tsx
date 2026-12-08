/*
 * The scroll hint: a strip that scrolls sideways (scrolling Tabs, a
 * DataTable) marks the edges with more beyond them, which its CSS fades.
 * jsdom lays nothing out, so the widths are given here.
 */
import { fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { DataTable, Tabs } from "..";

const widths = { scrollWidth: 0, clientWidth: 0 };
const originals = {
  scrollWidth: Object.getOwnPropertyDescriptor(HTMLElement.prototype, "scrollWidth"),
  clientWidth: Object.getOwnPropertyDescriptor(HTMLElement.prototype, "clientWidth"),
};

function layOut(scrollWidth: number, clientWidth: number) {
  widths.scrollWidth = scrollWidth;
  widths.clientWidth = clientWidth;
  Object.defineProperty(HTMLElement.prototype, "scrollWidth", { configurable: true, get: () => widths.scrollWidth });
  Object.defineProperty(HTMLElement.prototype, "clientWidth", { configurable: true, get: () => widths.clientWidth });
}

afterEach(() => {
  for (const [name, descriptor] of Object.entries(originals)) {
    if (descriptor) Object.defineProperty(HTMLElement.prototype, name, descriptor);
  }
});

const items = ["Progress", "Design & approval", "Verification", "Changed files", "Tokens"].map((label) => ({ id: label, label }));

describe("scroll hint", () => {
  it("marks scrolling tabs at the edges with more beyond them, and not at all when they fit", () => {
    layOut(600, 390);
    const { unmount } = render(<Tabs label="Run views" variant="secondary" overflow="scroll" items={items} />);
    const list = screen.getByRole("tablist", { name: "Run views" });
    expect(list).toHaveAttribute("data-more", "end");
    list.scrollLeft = 100;
    fireEvent.scroll(list);
    expect(list).toHaveAttribute("data-more", "both");
    list.scrollLeft = 210;
    fireEvent.scroll(list);
    expect(list).toHaveAttribute("data-more", "start");
    unmount();

    layOut(390, 390);
    render(<Tabs label="Fits" variant="secondary" overflow="scroll" items={items.slice(0, 2)} />);
    expect(screen.getByRole("tablist", { name: "Fits" })).not.toHaveAttribute("data-more");
  });

  it("leaves wrapping tabs unmarked", () => {
    layOut(600, 390);
    render(<Tabs label="Wrapping" items={items} />);
    expect(screen.getByRole("tablist", { name: "Wrapping" })).not.toHaveAttribute("data-more");
  });

  it("marks a table cut off at the right", () => {
    layOut(720, 390);
    render(<DataTable label="Gates" rows={[{ id: "clarify", gate: "clarify", output: "Show output" }]}
      columns={[{ key: "gate", label: "Gate" }, { key: "output", label: "Output" }]} />);
    expect(screen.getByRole("region", { name: "Gates" })).toHaveAttribute("data-more", "end");
  });
});
