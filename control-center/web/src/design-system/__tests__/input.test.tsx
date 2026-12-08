import { fireEvent, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Checkbox, Field, SegmentedControl, Select, Switch, TextField } from "..";

const forges = [
  { value: "github", label: "GitHub" },
  { value: "gitlab", label: "GitLab" },
] as const;

describe("Field", () => {
  it("labels a group control and describes it with the hint", () => {
    render(
      <Field label="Forge" kind="group" hint="Where the repository lives.">
        <SegmentedControl label="Forge" options={forges} />
      </Field>,
    );
    const group = screen.getByRole("radiogroup", { name: "Forge" });
    expect(group).toHaveAccessibleDescription("Where the repository lives.");
  });

  it("shows an error in place of the hint, and marks required", () => {
    render(
      <Field label="Run mode" kind="group" hint="unused" error="Choose a mode before dispatching." required>
        <SegmentedControl label="Run mode" options={forges} />
      </Field>,
    );
    expect(screen.getByText("Choose a mode before dispatching.")).toBeInTheDocument();
    expect(screen.queryByText("unused")).not.toBeInTheDocument();
    expect(screen.getByText("(required)")).toBeInTheDocument();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <Field label="Forge" kind="group" error="Pick one.">
        <SegmentedControl label="Forge" options={forges} />
      </Field>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("TextField", () => {
  it("is labelled, described by its hint and reports changes", async () => {
    const onChange = vi.fn();
    render(<TextField label="Repository" hint="owner/name on the forge" data onChange={onChange} />);
    const input = screen.getByRole("textbox", { name: "Repository" });
    expect(input).toHaveAccessibleDescription("owner/name on the forge");
    expect(input).toHaveAttribute("data-face", "data");
    await userEvent.type(input, "acme/web");
    expect(onChange).toHaveBeenLastCalledWith("acme/web", expect.anything());
  });

  it("marks an error as invalid and reads it out", () => {
    render(<TextField label="Daily budget" defaultValue="two million" error="Enter a number of tokens." />);
    const input = screen.getByRole("textbox", { name: "Daily budget" });
    expect(input).toBeInvalid();
    expect(input).toHaveAccessibleDescription("Enter a number of tokens.");
  });

  it("covers number, search, multiline, required, disabled and a hidden label", () => {
    render(
      <>
        <TextField label="Hands" type="number" defaultValue="3" required />
        <TextField label="Search runs" type="search" labelHidden />
        <TextField label="Notes" type="multiline" rows={3} />
        <TextField label="Worktree" disabled defaultValue="~/farm" />
      </>,
    );
    expect(screen.getByRole("spinbutton", { name: /Hands/ })).toBeRequired();
    expect(screen.getByRole("searchbox", { name: "Search runs" })).toBeInTheDocument();
    expect(screen.getByRole("textbox", { name: "Notes" }).tagName).toBe("TEXTAREA");
    expect(screen.getByRole("textbox", { name: "Worktree" })).toBeDisabled();
  });

  it("chooses a day within bounds in the data face", () => {
    const onChange = vi.fn();
    render(<TextField label="From (UTC)" type="date" min="2026-01-01" max="2026-12-31" defaultValue="2026-12-01" onChange={onChange} />);
    const input = screen.getByLabelText("From (UTC)");
    expect(input).toHaveAttribute("type", "date");
    expect(input).toHaveAttribute("min", "2026-01-01");
    expect(input).toHaveAttribute("max", "2026-12-31");
    expect(input).toHaveAttribute("data-face", "data");
    fireEvent.change(input, { target: { value: "2026-12-05" } });
    expect(onChange).toHaveBeenLastCalledWith("2026-12-05", expect.anything());
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <TextField label="From (UTC)" type="date" defaultValue="2026-12-01" />
        <TextField label="Repository" hint="owner/name" />
        <TextField label="Budget" error="Enter a number." />
        <TextField label="Search" type="search" labelHidden />
        <TextField label="Notes" type="multiline" />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("Switch", () => {
  it("turns on and off, with the word always shown", async () => {
    const onChange = vi.fn();
    render(<Switch label="Post comments" onChange={onChange} />);
    const sw = screen.getByRole("switch", { name: "Post comments" });
    expect(sw).not.toBeChecked();
    expect(screen.getByText("off")).toBeInTheDocument();
    await userEvent.click(sw);
    expect(sw).toBeChecked();
    expect(screen.getByText("on")).toBeInTheDocument();
    expect(onChange).toHaveBeenCalledWith(true);
  });

  it("toggles with Space and can be disabled", async () => {
    render(
      <>
        <Switch label="Automatic mode" />
        <Switch label="Remote terminal" disabled />
      </>,
    );
    await userEvent.tab();
    await userEvent.keyboard(" ");
    expect(screen.getByRole("switch", { name: "Automatic mode" })).toBeChecked();
    expect(screen.getByRole("switch", { name: "Remote terminal" })).toBeDisabled();
  });

  it("can take a fuller accessible name", () => {
    render(<Switch label="Review" accessibleLabel="Review acme/web" defaultChecked />);
    expect(screen.getByRole("switch", { name: "Review acme/web" })).toBeChecked();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <Switch label="Review" defaultChecked />
        <Switch label="Post" disabled />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("SegmentedControl", () => {
  const periods = [
    { value: "day", label: "Day" },
    { value: "week", label: "Week" },
    { value: "month", label: "Month", disabled: true },
    { value: "all", label: "All" },
  ] as const;

  it("selects with a click and with arrow keys, skipping disabled options", async () => {
    const onChange = vi.fn();
    render(<SegmentedControl label="Period" options={periods} defaultValue="week" onChange={onChange} />);
    expect(screen.getByRole("radio", { name: "Week" })).toBeChecked();
    await userEvent.tab();
    expect(screen.getByRole("radio", { name: "Week" })).toHaveFocus();
    await userEvent.keyboard("{ArrowRight}");
    expect(screen.getByRole("radio", { name: "All" })).toHaveFocus();
    expect(onChange).toHaveBeenLastCalledWith("all");
    await userEvent.keyboard("{Home}");
    expect(screen.getByRole("radio", { name: "Day" })).toBeChecked();
    await userEvent.click(screen.getByRole("radio", { name: "Week" }));
    expect(onChange).toHaveBeenLastCalledWith("week");
  });

  it("has one tab stop", async () => {
    render(<SegmentedControl label="Forge" options={forges} />);
    const radios = screen.getAllByRole("radio");
    expect(radios.filter((r) => r.tabIndex === 0)).toHaveLength(1);
  });

  it("can be disabled whole", () => {
    render(<SegmentedControl label="Forge" options={forges} disabled />);
    for (const radio of screen.getAllByRole("radio")) expect(radio).toBeDisabled();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<SegmentedControl label="Period" options={periods} />);
    await expectNoA11yViolations(container);
  });
});

describe("Checkbox", () => {
  it("checks, unchecks and reports", async () => {
    const onChange = vi.fn();
    render(<Checkbox label="Skip drafts" onChange={onChange} />);
    const box = screen.getByRole("checkbox", { name: "Skip drafts" });
    await userEvent.click(box);
    expect(box).toBeChecked();
    expect(onChange).toHaveBeenCalledWith(true, expect.anything());
    await userEvent.click(screen.getByText("Skip drafts"));
    expect(box).not.toBeChecked();
  });

  it("shows indeterminate, error, hint and disabled", () => {
    render(
      <>
        <Checkbox label="All authors" indeterminate />
        <Checkbox label="I have read the plan" error="Read the plan first." />
        <Checkbox label="Only paths" hint="Set the globs below." />
        <Checkbox label="Post comments" disabled />
      </>,
    );
    expect(screen.getByRole("checkbox", { name: "All authors" })).toBePartiallyChecked();
    const read = screen.getByRole("checkbox", { name: "I have read the plan" });
    expect(read).toBeInvalid();
    expect(read).toHaveAccessibleDescription("Read the plan first.");
    expect(screen.getByRole("checkbox", { name: "Only paths" })).toHaveAccessibleDescription("Set the globs below.");
    expect(screen.getByRole("checkbox", { name: "Post comments" })).toBeDisabled();
  });

  it("toggles with Space", async () => {
    render(<Checkbox label="Skip drafts" />);
    await userEvent.tab();
    await userEvent.keyboard(" ");
    expect(screen.getByRole("checkbox", { name: "Skip drafts" })).toBeChecked();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <Checkbox label="Skip drafts" defaultChecked />
        <Checkbox label="Read" error="Read it." />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("Select", () => {
  const repos = [
    { value: "web", label: "acme/web" },
    { value: "api", label: "acme/api" },
    { value: "docs", label: "acme/docs", disabled: true },
  ];

  it("starts on its placeholder and reports a choice", async () => {
    const onChange = vi.fn();
    render(<Select label="Repository" placeholder="Choose a repository" options={repos} onChange={onChange} />);
    const select = screen.getByRole("combobox", { name: "Repository" });
    expect(select).toHaveValue("");
    await userEvent.selectOptions(select, "api");
    expect(onChange).toHaveBeenCalledWith("api", expect.anything());
    expect(select).toHaveValue("api");
  });

  it("shows error and disabled", () => {
    render(
      <>
        <Select label="Tier" options={repos} error="No model for this tier." />
        <Select label="Provider" options={repos} disabled />
      </>,
    );
    expect(screen.getByRole("combobox", { name: "Tier" })).toBeInvalid();
    expect(screen.getByRole("combobox", { name: "Tier" })).toHaveAccessibleDescription("No model for this tier.");
    expect(screen.getByRole("combobox", { name: "Provider" })).toBeDisabled();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<Select label="Repository" placeholder="Choose" options={repos} hint="Watched by Code Review." />);
    await expectNoA11yViolations(container);
  });
});
