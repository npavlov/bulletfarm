import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { AppShell, Button, Divider, EmptyState, Grid, PageHeader, Panel, Row, Stack, Stat, Tabs } from "..";

const sections = [
  { id: "runs", label: "Runs", count: 3 },
  { id: "witness", label: "Code Review" },
  { id: "orders", label: "Orders" },
];

describe("Tabs", () => {
  it("selects with a click and moves with arrow keys", async () => {
    const onChange = vi.fn();
    render(<Tabs label="Sections" items={sections} onChange={onChange} />);
    expect(screen.getByRole("tab", { name: "Runs 3" })).toHaveAttribute("aria-selected", "true");
    await userEvent.click(screen.getByRole("tab", { name: "Orders" }));
    expect(onChange).toHaveBeenLastCalledWith("orders");
    expect(screen.getByRole("tab", { name: "Orders" })).toHaveFocus();
    await userEvent.keyboard("{ArrowRight}");
    expect(screen.getByRole("tab", { name: "Runs 3" })).toHaveFocus();
    expect(screen.getByRole("tab", { name: "Runs 3" })).toHaveAttribute("aria-selected", "true");
    await userEvent.keyboard("{End}");
    expect(onChange).toHaveBeenLastCalledWith("orders");
  });

  it("has one tab stop and points tabs at their panels", () => {
    render(<Tabs label="Run" variant="secondary" items={sections} defaultValue="witness" panelId={(id) => `panel-${id}`} />);
    const tabs = screen.getAllByRole("tab");
    expect(tabs.filter((t) => t.tabIndex === 0)).toEqual([screen.getByRole("tab", { name: "Code Review" })]);
    expect(screen.getByRole("tab", { name: "Code Review" })).toHaveAttribute("aria-controls", "panel-witness");
    expect(screen.getByRole("tablist")).toHaveAttribute("data-variant", "secondary");
  });

  it("is controlled when given a value", async () => {
    render(<Tabs label="Sections" items={sections} value="witness" />);
    await userEvent.click(screen.getByRole("tab", { name: "Orders" }));
    expect(screen.getByRole("tab", { name: "Code Review" })).toHaveAttribute("aria-selected", "true");
  });

  it("renders route navigation as native links with a current page", async () => {
    const onChange = vi.fn();
    render(<Tabs label="Sections" variant="navigation" items={sections} defaultValue="runs" href={id => `#/${id}`} onChange={onChange} />);
    expect(screen.queryByRole("tab")).toBeNull();
    expect(screen.getByRole("link", { name: "Runs 3" })).toHaveAttribute("aria-current", "page");
    const orders = screen.getByRole("link", { name: "Orders" });
    expect(orders).toHaveAttribute("href", "#/orders");
    await userEvent.click(orders);
    expect(onChange).toHaveBeenCalledWith("orders");
  });

  it("reads out what a count counts", () => {
    render(<Tabs label="Sections" variant="navigation" href={id => `#/${id}`}
      items={[{ id: "runs", label: "Runs", count: 2, countLabel: "runs need you" }, { id: "agents", label: "Agents" }]} />);
    expect(screen.getByRole("link", { name: "Runs 2 runs need you" })).toBeInTheDocument();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<Tabs label="Sections" items={sections} />);
    await expectNoA11yViolations(container);
  });
});

describe("Panel", () => {
  it("is a region named by its title, with actions", () => {
    render(
      <Panel title="PLAN" actions={<Button size="sm">Approve plan</Button>}>
        <p>Three hands.</p>
      </Panel>,
    );
    const region = screen.getByRole("region", { name: "PLAN" });
    expect(region).toContainElement(screen.getByRole("button", { name: "Approve plan" }));
    expect(screen.getByRole("heading", { level: 2, name: "PLAN" })).toBeInTheDocument();
  });

  it("can be plain", () => {
    render(<Panel>Plain</Panel>);
    expect(screen.queryByRole("heading")).not.toBeInTheDocument();
  });

  it("complains when nested", () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => undefined);
    render(
      <Panel title="OUTER">
        <Panel title="INNER">x</Panel>
      </Panel>,
    );
    expect(error).toHaveBeenCalledWith(expect.stringContaining("panels do not nest"));
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<Panel title="RUNS">Body</Panel>);
    await expectNoA11yViolations(container);
  });
});

describe("PageHeader", () => {
  it("is the page's h1 with its actions", async () => {
    const { container } = render(<PageHeader title="RUNS" actions={<Button tone="primary">Dispatch spec</Button>} />);
    expect(screen.getByRole("heading", { level: 1, name: "RUNS" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Dispatch spec" })).toBeInTheDocument();
    await expectNoA11yViolations(container);
  });
});

describe("Stack, Row, Grid, Divider", () => {
  it("lay out with gaps from the space scale", async () => {
    const { container } = render(
      <Stack gap={5}>
        <Row gap={2} justify="between" align="start" wrap={false}>
          <span>a</span>
          <span>b</span>
        </Row>
        <Divider />
        <Grid min="sm" gap={3}>
          <Stat label="One" value="1" />
        </Grid>
      </Stack>,
    );
    const [stack] = container.children;
    expect(stack).toHaveAttribute("data-gap", "5");
    expect(screen.getByText("a").parentElement).toHaveAttribute("data-justify", "between");
    expect(screen.getByText("a").parentElement).toHaveAttribute("data-wrap", "false");
    expect(screen.getByRole("separator")).toBeInTheDocument();
    await expectNoA11yViolations(container);
  });
});

describe("EmptyState", () => {
  it("says what will appear and offers the first action", async () => {
    const { container } = render(
      <EmptyState title="NO REVIEW ORDERS" icon="witness" action={<Button tone="primary">Create order</Button>}>
        An order tells Code Review which repository to watch.
      </EmptyState>,
    );
    expect(screen.getByRole("heading", { level: 2, name: "NO REVIEW ORDERS" })).toBeInTheDocument();
    expect(screen.getByText(/which repository to watch/)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Create order" })).toBeInTheDocument();
    await expectNoA11yViolations(container);
  });

  it("takes a lower heading level inside a panel", () => {
    render(<EmptyState title="NO RUNS" headingLevel={3}>Nothing yet.</EmptyState>);
    expect(screen.getByRole("heading", { level: 3 })).toBeInTheDocument();
  });
});

describe("AppShell", () => {
  it("frames a screen: logo, name, sections, theme, banner and main", async () => {
    const onNavigate = vi.fn();
    render(
      <AppShell tabs={sections} defaultActive="runs" onNavigate={onNavigate} banner={<p>Read-only</p>}>
        <PageHeader title="RUNS" />
      </AppShell>,
    );
    expect(screen.getByRole("banner")).toHaveTextContent("BULLET FARM");
    expect(screen.getByRole("navigation", { name: "Sections" })).toBeInTheDocument();
    expect(screen.getByRole("radiogroup", { name: "Theme" })).toBeInTheDocument();
    expect(screen.getByRole("main")).toContainElement(screen.getByRole("heading", { name: "RUNS" }));
    expect(screen.getByText("Read-only")).toBeInTheDocument();
    const review = screen.getByRole("link", { name: "Code Review" });
    expect(review).toHaveAttribute("href", "#/witness");
    await userEvent.click(review);
    expect(onNavigate).toHaveBeenCalledWith("witness");
  });

  it("offers a skip link first", async () => {
    render(
      <AppShell tabs={sections}>
        <p>Body</p>
      </AppShell>,
    );
    await userEvent.tab();
    const skip = screen.getByRole("link", { name: "Skip to content" });
    expect(skip).toHaveFocus();
    expect(skip.getAttribute("href")).toBe(`#${screen.getByRole("main").id}`);
  });

  it("moves focus to the content when the view changes, but not off a tab list", async () => {
    const view = (key: string) => (
      <AppShell tabs={sections} focusKey={key}>
        <Tabs label="Views" variant="secondary" items={sections} />
        <Button>Act</Button>
      </AppShell>
    );
    const { rerender } = render(view("runs"));
    screen.getByRole("button", { name: "Act" }).focus();
    rerender(view("runs/one"));
    expect(screen.getByRole("main")).toHaveFocus();
    const tab = screen.getByRole("tab", { name: "Runs 3" });
    tab.focus();
    await userEvent.keyboard("{ArrowRight}");
    rerender(view("runs/one/design"));
    expect(screen.getByRole("tab", { name: "Code Review" })).toHaveFocus();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <AppShell tabs={sections}>
        <PageHeader title="RUNS" />
      </AppShell>,
    );
    await expectNoA11yViolations(container);
  });

  it("names where the panel works, linking a fact to where it is changed", async () => {
    const { container } = render(
      <AppShell tabs={sections} context={[{ label: "City", value: "north" }, { label: "Rig", value: "widgets", href: "#/settings/rigs" }]}>
        <PageHeader title="RUNS" />
      </AppShell>,
    );
    const bar = screen.getByRole("banner");
    expect(within(bar).getByText("City").nextElementSibling).toHaveTextContent("north");
    expect(within(bar).getByRole("link", { name: "widgets" })).toHaveAttribute("href", "#/settings/rigs");
    await expectNoA11yViolations(container);
  });

  it("leaves the context out until it is known", () => {
    render(
      <AppShell tabs={sections} context={[]}>
        <p>Body</p>
      </AppShell>,
    );
    expect(screen.getByRole("banner").querySelector("dl")).toBeNull();
  });
});
