import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { ExampleScreen } from "../showcase/ExampleScreen";
import { Showcase } from "../showcase/Showcase";
import { specimens } from "../showcase/specimens";

// xterm.js needs canvas measurements jsdom lacks; TerminalView has its own tests.
vi.mock("@xterm/xterm", () => ({
  Terminal: function Terminal() {
    throw new Error("no canvas in jsdom");
  },
}));
vi.mock("@xterm/addon-fit", () => ({ FitAddon: function FitAddon() {} }));
vi.mock("@xterm/xterm/css/xterm.css", () => ({}));

describe("Showcase", () => {
  it("renders every specimen once in Night and once in Day", async () => {
    const { container } = render(<Showcase />);
    // A role query per specimen walks the whole page each time, which takes seconds.
    const regions = new Map(
      [...container.querySelectorAll("section[aria-labelledby]")].map((section) => [
        document.getElementById(section.getAttribute("aria-labelledby") ?? "")?.textContent,
        section,
      ]),
    );
    for (const specimen of specimens) {
      const section = regions.get(specimen.name);
      if (!section) throw new Error(`no region for specimen ${specimen.name}`);
      expect(section.querySelectorAll('[data-theme="dark"]').length, specimen.name).toBeGreaterThanOrEqual(1);
      expect(section.querySelectorAll('[data-theme="light"]').length, specimen.name).toBeGreaterThanOrEqual(1);
    }
    expect(container.querySelectorAll('[data-theme="dark"]').length).toBeGreaterThanOrEqual(specimens.length);
    // TerminalView loads its emulator after rendering; let it settle while the stand-in is in place.
    expect((await screen.findAllByText(/could not start the terminal/i)).length).toBeGreaterThan(0);
  });
});

describe("ExampleScreen", () => {
  it("composes a whole screen from the design system", () => {
    render(<ExampleScreen />);
    expect(screen.getByRole("heading", { level: 1, name: "RUNS" })).toBeInTheDocument();
    expect(screen.getAllByRole("article")).toHaveLength(3);
    expect(screen.getByRole("table", { name: "Units of run 0413" })).toBeInTheDocument();
  });
});
