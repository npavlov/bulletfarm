import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Count, DataTable, KeyValue, Meter, meterTone, Mono, Pill, SegmentBar, Stat, type DataTableColumn } from "..";

describe("Pill", () => {
  it.each(["ok", "wait", "bad", "idle"] as const)("shows the %s tone with its word", (tone) => {
    render(<Pill tone={tone}>{`state ${tone}`}</Pill>);
    expect(screen.getByText(`state ${tone}`)).toHaveAttribute("data-tone", tone);
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <Pill tone="ok">harvested</Pill>
        <Pill tone="bad">gate failed</Pill>
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("Count", () => {
  it("formats, caps and names what it counts", () => {
    render(
      <>
        <Count value={1500} max={9999} />
        <Count value={1200} />
        <Count value={3} label="runs" />
      </>,
    );
    expect(screen.getByText("1,500")).toBeInTheDocument();
    expect(screen.getByText("999+")).toBeInTheDocument();
    expect(screen.getByText("runs")).toBeInTheDocument();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<Count value={3} label="runs" />);
    await expectNoA11yViolations(container);
  });
});

describe("Stat", () => {
  it("shows label, value, unit and note", () => {
    render(<Stat label="Spent today" value="1,204,880" unit="tok" note="61% of the daily budget" />);
    expect(screen.getByText("Spent today")).toBeInTheDocument();
    expect(screen.getByText("1,204,880")).toBeInTheDocument();
    expect(screen.getByText("tok")).toBeInTheDocument();
    expect(screen.getByText("61% of the daily budget")).toBeInTheDocument();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<Stat label="Runs" value={2} />);
    await expectNoA11yViolations(container);
  });
});

describe("Meter", () => {
  it("takes its tone and words from the value", () => {
    expect(meterTone(10, 100)).toBe("ok");
    expect(meterTone(80, 100)).toBe("wait");
    expect(meterTone(100, 100)).toBe("bad");
    expect(meterTone(5, 0)).toBe("bad");
    render(
      <>
        <Meter label="Run" value={184220} max={400000} unit="tok" />
        <Meter label="Today" value={1704880} max={2000000} unit="tok" />
        <Meter label="Week" value={910400} max={800000} unit="tok" />
      </>,
    );
    expect(screen.getByRole("meter", { name: "Run" })).toHaveAttribute(
      "aria-valuetext",
      "184,220 / 400,000 tok, within budget",
    );
    expect(screen.getByText("close to limit")).toBeInTheDocument();
    const over = screen.getByRole("meter", { name: "Week" });
    expect(over).toHaveAttribute("aria-valuenow", "800000");
    expect(screen.getByText("over budget")).toBeInTheDocument();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<Meter label="Run" value={5} max={10} />);
    await expectNoA11yViolations(container);
  });
});

describe("SegmentBar", () => {
  it("says in words what the colours show", () => {
    render(<SegmentBar segments={["ok", "ok", "wait", "idle", "bad"]} />);
    expect(screen.getByRole("img", { name: "Units: 2 done, 1 in motion, 1 failed, 1 not started" })).toBeInTheDocument();
    expect(screen.getByText("Units: 2 done, 1 in motion, 1 failed, 1 not started")).toBeVisible();
  });

  it("handles no segments", () => {
    render(<SegmentBar segments={[]} label="Gates" />);
    expect(screen.getByRole("img", { name: "Gates: none" })).toBeInTheDocument();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<SegmentBar segments={["ok", "bad"]} />);
    await expectNoA11yViolations(container);
  });
});

describe("KeyValue", () => {
  it("renders terms and values", () => {
    render(<KeyValue items={[{ label: "Run", value: "run 0413", data: true }, { label: "Mode", value: "Manual" }]} />);
    const terms = screen.getAllByRole("term");
    expect(terms.map((t) => t.textContent)).toEqual(["Run", "Mode"]);
    expect(screen.getByText("run 0413")).toHaveAttribute("data-face", "data");
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<KeyValue items={[{ label: "Run", value: "0413" }]} />);
    await expectNoA11yViolations(container);
  });
});

describe("Mono", () => {
  it("renders inline code", () => {
    render(<Mono>~/farm/worktrees/run-0413</Mono>);
    expect(screen.getByText("~/farm/worktrees/run-0413").tagName).toBe("CODE");
  });

  it("copies a block and says so", async () => {
    const user = userEvent.setup();
    const writeText = vi.spyOn(navigator.clipboard, "writeText").mockResolvedValue();
    render(
      <Mono variant="block" label="Command">
        bulletfarm dispatch spec.md
      </Mono>,
    );
    await user.click(screen.getByRole("button", { name: "Copy" }));
    expect(writeText).toHaveBeenCalledWith("bulletfarm dispatch spec.md");
    expect(await screen.findByRole("button", { name: "Copied" })).toBeInTheDocument();
    expect(screen.getByRole("status")).toHaveTextContent("Copied to the clipboard");
  });

  it("selects the text when the clipboard is refused", async () => {
    const user = userEvent.setup();
    vi.spyOn(navigator.clipboard, "writeText").mockRejectedValue(new Error("denied"));
    render(<Mono variant="block">gc start</Mono>);
    await user.click(screen.getByRole("button", { name: "Copy" }));
    expect(await screen.findByRole("button", { name: "Press Ctrl+C" })).toBeInTheDocument();
    expect(window.getSelection()?.toString()).toBe("gc start");
  });

  it("has a focusable scroll region and no accessibility violations", async () => {
    const { container } = render(
      <>
        <Mono>run-0413</Mono>
        <Mono variant="block" label="Command">
          gc start
        </Mono>
      </>,
    );
    expect(screen.getByRole("region", { name: "Command" })).toHaveAttribute("tabindex", "0");
    await expectNoA11yViolations(container);
  });
});

describe("DataTable", () => {
  interface Row {
    id: string;
    role: string;
    tokens: number;
  }
  const rows: Row[] = [
    { id: "a", role: "Hand 2", tokens: 44102 },
    { id: "b", role: "Architect", tokens: 21904 },
    { id: "c", role: "Hand 10", tokens: 58310 },
  ];
  const columns: DataTableColumn<Row>[] = [
    { key: "role", label: "Role", sortable: true },
    { key: "tokens", label: "Tokens", numeric: true, sortable: true, render: (r) => r.tokens.toLocaleString("en-US") },
  ];

  function bodyColumn(index: number): string[] {
    const body = screen.getAllByRole("rowgroup")[1] as HTMLElement;
    return within(body)
      .getAllByRole("row")
      .map((row) => within(row).getAllByRole("cell")[index]?.textContent ?? "");
  }

  it("renders rows, right-aligns numbers and names the table", () => {
    render(<DataTable label="Units of run 0413" columns={columns} rows={rows} />);
    expect(screen.getByRole("table", { name: "Units of run 0413" })).toBeInTheDocument();
    expect(screen.getByRole("region", { name: "Units of run 0413" })).toHaveAttribute("tabindex", "0");
    expect(screen.getByRole("columnheader", { name: /Tokens/ })).toHaveAttribute("data-numeric", "true");
    expect(bodyColumn(1)).toEqual(["44,102", "21,904", "58,310"]);
  });

  it("sorts by a column, both ways, and says so", async () => {
    render(<DataTable label="Units" columns={columns} rows={rows} />);
    const header = screen.getByRole("columnheader", { name: /Tokens/ });
    expect(header).toHaveAttribute("aria-sort", "none");
    await userEvent.click(within(header).getByRole("button"));
    expect(header).toHaveAttribute("aria-sort", "ascending");
    expect(bodyColumn(1)).toEqual(["21,904", "44,102", "58,310"]);
    await userEvent.click(within(header).getByRole("button"));
    expect(header).toHaveAttribute("aria-sort", "descending");
    expect(bodyColumn(1)).toEqual(["58,310", "44,102", "21,904"]);
  });

  it("sorts text in natural order", async () => {
    render(<DataTable label="Units" columns={columns} rows={rows} defaultSort={{ key: "role", direction: "ascending" }} />);
    expect(bodyColumn(0)).toEqual(["Architect", "Hand 2", "Hand 10"]);
  });

  it("says what will appear when empty, in compact density", () => {
    render(<DataTable label="Units" columns={columns} rows={[]} density="compact" empty="No units yet." />);
    expect(screen.getByRole("cell", { name: "No units yet." })).toHaveAttribute("colspan", "2");
    expect(screen.getByRole("table")).toHaveAttribute("data-density", "compact");
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<DataTable label="Units" columns={columns} rows={rows} />);
    await expectNoA11yViolations(container);
  });
});
