import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { render, screen, within } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Stepper, stepStateWords, summarizeSteps, type StepperStep } from "..";

const steps: StepperStep[] = [
  { id: "questions", label: "Questions", state: "skipped", detail: "not requested" },
  { id: "design", label: "Design", state: "done", detail: "revision 2" },
  { id: "approval", label: "Approval", state: "waiting" },
  { id: "implement", label: "Implement", state: "pending" },
];

describe("Stepper", () => {
  it("lists every stage in order with its state in words", () => {
    render(<Stepper label="Run stages" steps={steps} />);
    const list = screen.getByRole("list", { name: "Run stages" });
    expect(list.tagName).toBe("OL");
    const items = within(list).getAllByRole("listitem");
    expect(items.map((item) => item.getAttribute("data-state"))).toEqual(["skipped", "done", "waiting", "pending"]);
    expect(items[1]).toHaveTextContent("Design");
    expect(items[1]).toHaveTextContent("done");
    expect(items[1]).toHaveTextContent("revision 2");
    expect(items[2]).toHaveTextContent("needs you");
    expect(items[3]).toHaveTextContent("not started");
  });

  it("marks the stage the run is at with aria-current", () => {
    render(<Stepper label="Run stages" steps={steps} />);
    const current = screen.getAllByRole("listitem").filter((item) => item.getAttribute("aria-current") === "step");
    expect(current).toHaveLength(1);
    expect(current[0]).toHaveTextContent("Approval");
  });

  it.each(Object.keys(stepStateWords) as StepperStep["state"][])("gives the %s state a word", (state) => {
    render(<Stepper label="One stage" steps={[{ id: "only", label: "Only", state }]} />);
    expect(screen.getByRole("listitem")).toHaveTextContent(stepStateWords[state]);
  });

  it("compact keeps every word for assistive technology and writes out the current stage", () => {
    const running: StepperStep[] = [
      { id: "design", label: "Design", state: "done" },
      { id: "implement", label: "Implement", state: "current", detail: "3/5 units" },
      { id: "draft", label: "Draft", state: "pending" },
    ];
    render(<Stepper label="Run stages" steps={running} density="compact" />);
    const items = screen.getAllByRole("listitem");
    expect(items[1]).toHaveTextContent("Implement: in progress, 3/5 units");
    expect(items[1]).toHaveAttribute("aria-current", "step");
    expect(screen.getByText("Implement 3/5 units")).toBeVisible();
  });

  // jsdom lays nothing out, so the two declarations that keep a table column from
  // overlapping the next one are checked in the stylesheet.
  it("compact keeps its cells' width and never cuts the stage's name", () => {
    const css = readFileSync(resolve(process.cwd(), "src/design-system/Stepper.module.css"), "utf8");
    const rule = (selector: string) => css.slice(css.indexOf(`\n${selector} {`)).split("}")[0];
    expect(rule('.steps[data-density="compact"]')).toContain("min-width: max-content");
    expect(rule(".summary")).toContain("white-space: normal");
    expect(rule(".summary")).not.toMatch(/ellipsis|overflow: hidden/);
  });

  it("summarizes the run for a table row", () => {
    expect(summarizeSteps(steps)).toBe("Approval · needs you");
    expect(summarizeSteps([{ id: "a", label: "A", state: "done" }, { id: "b", label: "B", state: "skipped" }])).toBe("Done");
    expect(summarizeSteps([{ id: "a", label: "A", state: "pending" }])).toBe("Not started");
    expect(summarizeSteps([{ id: "a", label: "Test", state: "blocked", detail: "unit api failed" }])).toBe(
      "Test unit api failed · blocked",
    );
    // A detail that starts with the stage's own name does not repeat it.
    expect(summarizeSteps([{ id: "i", label: "Integrate", state: "failed", detail: "integrate failed after 3 of 3 attempts" }])).toBe(
      "Integrate failed after 3 of 3 attempts · failed",
    );
    expect(summarizeSteps([{ id: "t", label: "Test", state: "current", detail: "tester running" }])).toBe("Test tester running");
  });

  it("has no aria-current when nothing is in progress", () => {
    render(<Stepper label="Run stages" steps={[{ id: "a", label: "A", state: "done" }]} />);
    expect(screen.getByRole("listitem")).not.toHaveAttribute("aria-current");
  });

  it("has no accessibility violations in either density", async () => {
    const { container } = render(
      <>
        <Stepper label="Regular stages" steps={steps} />
        <Stepper label="Compact stages" steps={steps} density="compact" />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});
