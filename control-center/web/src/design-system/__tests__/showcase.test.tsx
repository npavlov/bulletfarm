import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { ExampleScreen } from "../showcase/ExampleScreen";
import { Showcase } from "../showcase/Showcase";
import { specimens } from "../showcase/specimens";

describe("Showcase", () => {
  it("renders every specimen once in Night and once in Day", () => {
    const { container } = render(<Showcase />);
    for (const specimen of specimens) {
      const section = screen.getByRole("region", { name: specimen.name });
      expect(section.querySelectorAll('[data-theme="dark"]').length, specimen.name).toBeGreaterThanOrEqual(1);
      expect(section.querySelectorAll('[data-theme="light"]').length, specimen.name).toBeGreaterThanOrEqual(1);
    }
    expect(container.querySelectorAll('[data-theme="dark"]').length).toBeGreaterThanOrEqual(specimens.length);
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
