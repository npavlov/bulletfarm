import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import {
  Banner, Button, DataTable, Dialog, FilterBar, Freshness, LogView, PageHeader, Pill, RunCard, Select, TabPanel, Tabs, Text, Timestamp,
  type DataTableColumn, type DataTableSort,
} from "..";

afterEach(() => {
  window.history.replaceState(null, "", "/");
});

describe("Button with href", () => {
  it("navigates as a link with the button's look, and says when it opens a new tab", async () => {
    render(<>
      <Button href="#/runs/a91" size="sm">Open</Button>
      <Button href="https://example.invalid/pull/9" tone="primary">Open draft</Button>
    </>);
    const open = screen.getByRole("link", { name: "Open" });
    expect(open).toHaveAttribute("href", "#/runs/a91");
    expect(open).toHaveAttribute("data-tone", "secondary");
    expect(open).not.toHaveAttribute("target");
    const draft = screen.getByRole("link", { name: /Open draft.*opens in a new tab/ });
    expect(draft).toHaveAttribute("target", "_blank");
    expect(draft).toHaveAttribute("rel", "noopener noreferrer");
    await expectNoA11yViolations(document.body.firstElementChild as Element);
  });

  it("is a disabled button when disabled, loading, or given a script URL", () => {
    render(<>
      <Button href="#/runs" disabled>Open</Button>
      <Button href="#/runs" loading>Opening</Button>
      <Button href="javascript:alert(1)">Run</Button>
    </>);
    expect(screen.queryByRole("link")).toBeNull();
    expect(screen.getAllByRole("button").every((button) => (button as HTMLButtonElement).disabled)).toBe(true);
  });
});

interface Row { id: string; name: string; tier: string; tokens: number }
const rows: Row[] = [
  { id: "a", name: "Architect", tier: "strong", tokens: 300 },
  { id: "b", name: "Hand", tier: "cheap", tokens: 100 },
];
const columns: DataTableColumn<Row>[] = [
  { key: "name", label: "Role", sortable: true, render: (row) => <a href={`#/units/${row.id}`}>{row.name}</a> },
  { key: "tier", label: "Tier", hideBelow: "narrow" },
  { key: "tokens", label: "Tokens", numeric: true, sortable: true },
  { key: "note", label: "Note", align: "end", render: () => "—" },
];

describe("DataTable variants", () => {
  it("marks columns hidden on phones and aligned to the end", () => {
    render(<DataTable label="Units" rows={rows} columns={columns} />);
    expect(screen.getByRole("columnheader", { name: "Tier" })).toHaveAttribute("data-hide", "narrow");
    expect(screen.getByRole("columnheader", { name: "Note" })).toHaveAttribute("data-align", "end");
  });

  it("marks short text that wraps in a table with many columns, and the column a wide table drops first", () => {
    render(<DataTable label="Runs" rows={rows} columns={[{ key: "name", label: "Run", wrap: "narrow" }, { key: "tier", label: "Updated", hideBelow: "medium" }]} />);
    expect(screen.getByRole("columnheader", { name: "Run" })).toHaveAttribute("data-wrap", "narrow");
    expect(screen.getByRole("columnheader", { name: "Updated" })).toHaveAttribute("data-hide", "medium");
  });

  it("shows a toolbar above the table and a table skeleton while loading", () => {
    const { rerender } = render(<DataTable label="Units" rows={[]} columns={columns} loading toolbar={<span>Filters here</span>} />);
    expect(screen.getByText("Filters here")).toBeVisible();
    expect(screen.getByRole("status")).toHaveTextContent("Loading Units");
    expect(screen.queryByRole("table")).toBeNull();
    rerender(<DataTable label="Units" rows={rows} columns={columns} toolbar={<span>Filters here</span>} />);
    expect(screen.getByRole("table", { name: "Units" })).toBeVisible();
    expect(screen.getByText("Filters here")).toBeVisible();
  });

  it("offers one action beside the empty text", async () => {
    const clear = vi.fn();
    render(<DataTable label="Units" rows={[]} columns={columns} empty="No units match these filters." emptyAction={<Button size="sm" onClick={clear}>Clear filters</Button>} />);
    expect(screen.getByText("No units match these filters.")).toBeVisible();
    await userEvent.click(screen.getByRole("button", { name: "Clear filters" }));
    expect(clear).toHaveBeenCalledOnce();
  });

  it("follows a controlled sort and reports the next one", async () => {
    function Controlled() {
      const [sort, setSort] = useState<DataTableSort>({ key: "tokens", direction: "descending" });
      return <><DataTable label="Units" rows={rows} columns={columns} sort={sort} onSortChange={setSort} /><output>{JSON.stringify(sort)}</output></>;
    }
    render(<Controlled />);
    const names = () => screen.getAllByRole("row").slice(1).map((row) => within(row).getAllByRole("cell")[0]?.textContent);
    expect(names()).toEqual(["Architect", "Hand"]);
    await userEvent.click(screen.getByRole("button", { name: /Tokens/ }));
    expect(names()).toEqual(["Hand", "Architect"]);
    expect(screen.getByRole("status")).toHaveTextContent('"direction":"ascending"');
  });

  it("opens a row from a click outside its controls, leaving its own link to the keyboard", async () => {
    window.history.replaceState(null, "", "/#/units");
    render(<DataTable label="Units" rows={rows} columns={columns} rowHref={(row) => `#/units/${row.id}/detail`} />);
    await userEvent.click(screen.getByText("strong"));
    expect(window.location.hash).toBe("#/units/a/detail");
    await userEvent.click(screen.getByRole("link", { name: "Hand" }));
    expect(window.location.hash).toBe("#/units/b");
    await expectNoA11yViolations(document.body.firstElementChild as Element);
  });
});

describe("FilterBar", () => {
  it("lays out search and filters, announces the result and clears only while filtering", async () => {
    const clear = vi.fn();
    const search = vi.fn();
    const { rerender } = render(<FilterBar search={{ value: "", onChange: search, label: "Search runs" }} summary="37 runs">
      <Select label="Type" options={[{ value: "", label: "All types" }]} />
    </FilterBar>);
    expect(screen.getByRole("search")).toBeVisible();
    expect(screen.queryByRole("button", { name: "Clear filters" })).toBeNull();
    await userEvent.type(screen.getByRole("searchbox", { name: "Search runs" }), "x");
    expect(search).toHaveBeenCalledWith("x");
    rerender(<FilterBar search={{ value: "x", onChange: search, label: "Search runs" }} summary="3 of 37 runs" onClear={clear}>
      <Select label="Type" options={[{ value: "", label: "All types" }]} />
    </FilterBar>);
    expect(screen.getByRole("status")).toHaveTextContent("3 of 37 runs");
    await userEvent.click(screen.getByRole("button", { name: "Clear filters" }));
    expect(clear).toHaveBeenCalledOnce();
    await expectNoA11yViolations(document.body.firstElementChild as Element);
  });
});

describe("Timestamp", () => {
  const now = new Date("2026-12-08T14:00:00Z");
  it.each([
    ["2026-12-08T13:59:40Z", "just now"],
    ["2026-12-08T13:56:00Z", "4 min ago"],
    ["2026-12-08T11:00:00Z", "3 h ago"],
    ["2026-12-07T14:00:00Z", "1 day ago"],
    ["2026-12-05T14:00:00Z", "3 days ago"],
    ["2026-12-08T14:10:00Z", "in 10 min"],
  ])("reads %s as %s", (value, words) => {
    render(<Timestamp value={value} now={now} />);
    const time = screen.getByText(words);
    expect(time.tagName).toBe("TIME");
    expect(time).toHaveAttribute("dateTime", new Date(value).toISOString());
  });

  it("shows the absolute time on focus and describes itself with it", async () => {
    render(<Timestamp value="2026-12-08T13:56:00Z" now={now} />);
    await userEvent.tab();
    const time = screen.getByText("4 min ago");
    expect(time).toHaveFocus();
    expect(screen.getByRole("tooltip")).toHaveTextContent("2026");
    expect(time).toHaveAccessibleDescription(/2026/);
    await expectNoA11yViolations(document.body.firstElementChild as Element);
  });

  it("shows an unreadable value as it is", () => {
    render(<Timestamp value="not a time" />);
    expect(screen.getByText("not a time")).toBeVisible();
  });
});

describe("Freshness", () => {
  it("says how fresh the data is and offers the one manual refresh", async () => {
    const refresh = vi.fn();
    const at = new Date("2026-12-08T14:02:31");
    const { rerender } = render(<Freshness state="live" at={at} onRefresh={refresh} />);
    expect(screen.getByText(/^Live · updated 14:02:31$/)).toBeVisible();
    await userEvent.click(screen.getByRole("button", { name: "Refresh now" }));
    expect(refresh).toHaveBeenCalledOnce();
    rerender(<Freshness state="stale" at={at} reason="gc unreachable" onRefresh={refresh} />);
    expect(screen.getByText("Stale since 14:02:31 (gc unreachable)")).toBeVisible();
    rerender(<Freshness state="refreshing" at={at} onRefresh={refresh} />);
    expect(screen.getByText(/^Refreshing · updated /)).toBeInTheDocument();
    rerender(<Freshness state="refreshing" onRefresh={refresh} />);
    expect(screen.getByRole("button", { name: "Refresh now" })).toBeDisabled();
    rerender(<Freshness state="offline" reason="runs could not be read" />);
    expect(screen.getByText("Offline (runs could not be read)")).toBeVisible();
    expect(screen.queryByRole("button")).toBeNull();
  });
});

describe("Text", () => {
  it("renders prose as a paragraph or inline, in three variants", () => {
    render(<>
      <Text>Body text.</Text>
      <Text variant="muted">Muted text.</Text>
      <Text variant="small" as="span">Small text.</Text>
    </>);
    expect(screen.getByText("Body text.").tagName).toBe("P");
    expect(screen.getByText("Muted text.")).toHaveAttribute("data-variant", "muted");
    expect(screen.getByText("Small text.").tagName).toBe("SPAN");
  });
});

describe("PageHeader resource variant", () => {
  it("has a back control, a breadcrumb with the current page, a state, a meta line and freshness", async () => {
    render(<PageHeader title="checkout-coupons" titleFace="text" back={{ label: "Runs", href: "#/runs?tab=active" }}
      breadcrumb={[{ label: "Runs", href: "#/runs?tab=active" }, { label: "Feature" }, { label: "checkout-coupons" }]}
      status={<Pill tone="wait">Awaiting approval</Pill>} meta={<span>Feature · Full</span>}
      freshness={<Freshness state="live" />} actions={<Button tone="primary">Review design</Button>} />);
    expect(screen.getByRole("link", { name: "Back to Runs" })).toHaveAttribute("href", "#/runs?tab=active");
    expect(screen.getByRole("link", { name: "Back to Runs" })).toHaveTextContent("← Runs");
    const trail = screen.getByRole("navigation", { name: "Breadcrumb" });
    expect(within(trail).getAllByRole("listitem")).toHaveLength(3);
    expect(within(trail).getByText("checkout-coupons")).toHaveAttribute("aria-current", "page");
    const title = screen.getByRole("heading", { level: 1, name: "checkout-coupons" });
    expect(title).toHaveAttribute("data-face", "text");
    expect(screen.getByText("Awaiting approval")).toBeVisible();
    expect(screen.getByText("Feature · Full")).toBeVisible();
    expect(screen.getByText("Live")).toBeVisible();
    await expectNoA11yViolations(document.body.firstElementChild as Element);
  });

  it("stays a plain page header without the resource slots", () => {
    render(<PageHeader title="RUNS" />);
    expect(screen.queryByRole("navigation")).toBeNull();
    expect(screen.getByRole("heading", { level: 1, name: "RUNS" })).toHaveAttribute("data-face", "display");
  });
});

describe("Banner next-step variant", () => {
  it("takes a title instead of the tone word and a quieter meta line", async () => {
    render(<Banner tone="wait" title="Next" meta="Advances: You" action={<Button size="sm">Review design</Button>}>
      The reviewed design waits for your approval.
    </Banner>);
    const banner = screen.getByRole("status");
    expect(banner).toHaveTextContent("Next");
    expect(banner).not.toHaveTextContent("Heads up");
    expect(banner).toHaveTextContent("Advances: You");
    expect(within(banner).getByRole("button", { name: "Review design" })).toBeVisible();
    await expectNoA11yViolations(document.body.firstElementChild as Element);
  });

  it("is one compact line whose detail can hold any content behind a closed inline disclosure", async () => {
    const user = userEvent.setup();
    render(<Banner density="compact" tone="bad" title="Failed" meta="Advances: You"
      action={<Button size="sm">Abort run…</Button>} detailLabel="Gate error, attempt 3"
      detail={<LogView label="Gate output, attempt 3" lines={["ok", "final gate unavailable"]} />}>
      Integrate failed after 3 of 3 attempts.
    </Banner>);
    const banner = screen.getByRole("alert");
    expect(banner).toHaveAttribute("data-density", "compact");
    expect(banner).toHaveAttribute("data-tone", "bad");
    expect(banner).toHaveTextContent("Failed");
    expect(banner).not.toHaveTextContent("Problem");
    const details = within(banner).getByText("Gate error, attempt 3").closest("details") as HTMLElement;
    expect(details).toHaveAttribute("data-variant", "inline");
    expect(details).not.toHaveAttribute("open");
    await user.click(within(banner).getByText("Gate error, attempt 3"));
    expect(within(banner).getByRole("log", { name: "Gate output, attempt 3" })).toHaveTextContent("final gate unavailable");
    await expectNoA11yViolations(document.body.firstElementChild as Element);
  });

  it("stays a filled strip by default and shows a string detail as a copyable block", () => {
    render(<Banner tone="wait" detail="gc: exit 1">Reload failed.</Banner>);
    const banner = screen.getByText("Reload failed.").closest("[role=status]") as HTMLElement;
    expect(banner).toHaveAttribute("data-density", "regular");
    expect(within(banner).getByRole("region", { name: "Technical details", hidden: true })).toHaveTextContent("gc: exit 1");
  });
});

describe("Tabs overflow and TabPanel", () => {
  it("keeps many tabs on one scrolling line and pairs a panel with its tab", async () => {
    const scroll = vi.fn();
    Element.prototype.scrollIntoView = scroll;
    try {
      render(<>
        <Tabs label="Run views" variant="secondary" overflow="scroll" value="b" panelId={(id) => `p-${id}`}
          items={[{ id: "a", label: "Progress" }, { id: "b", label: "Verification", count: 1 }]} />
        <TabPanel id="p-b"><span>Gates</span></TabPanel>
      </>);
      expect(screen.getByRole("tablist")).toHaveAttribute("data-overflow", "scroll");
      expect(scroll).toHaveBeenCalled();
      expect(screen.getByRole("tabpanel", { name: "Verification 1" })).toHaveTextContent("Gates");
      await expectNoA11yViolations(document.body.firstElementChild as Element);
    } finally {
      delete (Element.prototype as { scrollIntoView?: unknown }).scrollIntoView;
    }
  });
});

describe("Dialog size", () => {
  it("can be large", () => {
    render(<Dialog open size="lg" title="Answer questions" onClose={() => undefined}><span>Questions</span></Dialog>);
    expect(screen.getByRole("dialog", { name: "Answer questions" })).toHaveAttribute("data-size", "lg");
  });
});

describe("RunCard next action", () => {
  it("leaves out empty next-action rows instead of showing blanks", () => {
    render(<RunCard title="Export" runId="run 1" tone="ok" status="harvested" nextAction={{ currentStep: "Draft", waitingFor: "", advanceBy: " " }} />);
    expect(screen.getByText("Current step")).toBeVisible();
    expect(screen.queryByText("Waiting for")).toBeNull();
    expect(screen.queryByText("Can advance")).toBeNull();
  });
});
