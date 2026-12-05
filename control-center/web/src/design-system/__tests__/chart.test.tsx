import { render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Chart, type ChartSeries } from "../Chart";
import { formatCompact, labelStep, niceTicks, truncate } from "../chartScale";
import { chartSpecimens } from "../showcase/specimens-chart";

const roles = ["Architect", "Hands", "Code Review", "QA"];
const byRole: ChartSeries[] = [{ name: "Spend", values: [120400, 488200, 96100, 31800] }];

const days = ["Mon", "Tue", "Wed"];
const byTier: ChartSeries[] = [
  { name: "strong", values: [120400, 98000, 0] },
  { name: "standard", values: [40200, 51000, 12000] },
  { name: "cheap", values: [310000, 288500, 90100] },
];

function tableRows(): string[][] {
  const table = screen.getByRole("table");
  return within(table)
    .getAllByRole("row")
    .map((row) => [...row.querySelectorAll("th, td")].map((c) => c.textContent ?? ""));
}

describe("chart scale", () => {
  it("picks 0 and three to five round ticks, the last at or above the max", () => {
    expect(niceTicks(100)).toEqual([0, 25, 50, 75, 100]);
    expect(niceTicks(120400)).toEqual([0, 25000, 50000, 75000, 100000, 125000]);
    expect(niceTicks(7, true)).toEqual([0, 2, 4, 6, 8]);
    expect(niceTicks(0.9)).toEqual([0, 0.25, 0.5, 0.75, 1]);
    for (const max of [3, 17, 999, 1234, 48000, 2_000_001, 9_999_999]) {
      const ticks = niceTicks(max);
      expect(ticks[0]).toBe(0);
      expect(ticks.length - 1, String(max)).toBeGreaterThanOrEqual(3);
      expect(ticks.length - 1, String(max)).toBeLessThanOrEqual(5);
      expect(ticks[ticks.length - 1]).toBeGreaterThanOrEqual(max);
    }
  });

  it("keeps integer ticks whole and copes with nothing to scale", () => {
    expect(niceTicks(2, true)).toEqual([0, 1, 2]);
    expect(niceTicks(0, true)).toEqual([0, 1]);
    expect(niceTicks(-5)).toEqual([0, 0.25, 0.5, 0.75, 1]);
    expect(niceTicks(Number.NaN, true)).toEqual([0, 1]);
    expect(niceTicks(10, true).every(Number.isInteger)).toBe(true);
  });

  it("formats axis numbers compactly", () => {
    expect(formatCompact(0)).toBe("0");
    expect(formatCompact(950)).toBe("950");
    expect(formatCompact(2500)).toBe("2.5K");
    expect(formatCompact(125000)).toBe("125K");
    expect(formatCompact(1_204_880)).toBe("1.2M");
  });

  it("thins labels and shortens text", () => {
    expect(labelStep(30, 40)).toBe(1);
    expect(labelStep(50, 40)).toBe(2);
    expect(labelStep(130, 40)).toBe(4);
    expect(labelStep(30, 0)).toBe(1);
    expect(truncate("Architect", 20)).toBe("Architect");
    expect(truncate("Architect", 5)).toBe("Arch…");
    expect(truncate("Architect", 1)).toBe("…");
  });
});

describe("Chart", () => {
  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("draws grouped bars with hover text and carries the data in a table", () => {
    const { container } = render(<Chart kind="bar" title="Spend by role" categories={roles} series={byRole} unit="tok" />);
    const figure = screen.getByRole("figure", { name: "Spend by role tok" });
    expect(container.querySelector("svg")).toHaveAttribute("aria-hidden", "true");
    const bars = container.querySelectorAll("rect[data-series='1']");
    expect(bars).toHaveLength(4);
    expect(bars[0]?.querySelector("title")).toHaveTextContent("Spend · Architect: 120,400 tok");
    expect(within(figure).getByRole("table", { name: "Spend by role tok" })).toBeInTheDocument();
    expect(tableRows()).toEqual([
      ["Category", "Spend"],
      ["Architect", "120,400 tok"],
      ["Hands", "488,200 tok"],
      ["Code Review", "96,100 tok"],
      ["QA", "31,800 tok"],
    ]);
    expect(screen.getByRole("listitem")).toHaveTextContent("Spend");
  });

  it("draws an axis from 0 with compact labels", () => {
    const { container } = render(<Chart kind="bar" title="Spend by role" categories={roles} series={byRole} />);
    const labels = [...container.querySelectorAll("svg text")].map((t) => t.textContent);
    expect(labels).toEqual(expect.arrayContaining(["0", "100K", "500K", "Architect", "QA"]));
  });

  it("stacks series per category, skips zero segments and adds a total column", () => {
    const { container } = render(
      <Chart kind="stacked" title="Spend by tier" categories={days} series={byTier} categoryLabel="Day" />,
    );
    expect(container.querySelectorAll("rect[data-series]")).toHaveLength(8);
    expect(container.querySelector("rect[data-series='3'] title")).toHaveTextContent("cheap · Mon: 310,000");
    expect(tableRows()).toEqual([
      ["Day", "strong", "standard", "cheap", "Total"],
      ["Mon", "120,400", "40,200", "310,000", "470,600"],
      ["Tue", "98,000", "51,000", "288,500", "437,500"],
      ["Wed", "0", "12,000", "90,100", "102,100"],
    ]);
    expect(screen.getAllByRole("listitem").map((li) => li.textContent)).toEqual(["strong", "standard", "cheap"]);
    // Segments of one category share their x and touch: the outline between them is the gap.
    const mon = [...container.querySelectorAll("rect[data-series]")].slice(0, 3);
    expect(new Set(mon.map((r) => r.getAttribute("x"))).size).toBe(1);
    const [a, b] = mon;
    expect(Number(a?.getAttribute("y"))).toBe(Number(b?.getAttribute("y")) + Number(b?.getAttribute("height")));
  });

  it("draws a line with a square marker per point and uses a custom format", () => {
    const { container } = render(
      <Chart
        kind="line"
        title="Daily spend"
        categories={days}
        series={[{ name: "All roles", values: [1500, 2500, 1000] }]}
        format={(n) => `${n / 1000}k`}
        unit="tok"
      />,
    );
    expect(container.querySelectorAll("g[data-series='1'] > path[data-dash]")).toHaveLength(1);
    const markers = container.querySelectorAll("g[data-series='1'] rect");
    expect(markers).toHaveLength(3);
    expect(markers[0]).toHaveAttribute("width", markers[0]?.getAttribute("height") ?? "");
    expect(markers[1]?.querySelector("title")).toHaveTextContent("All roles · Tue: 2.5k tok");
    expect(tableRows()[2]).toEqual(["Tue", "2.5k tok"]);
  });

  it("distinguishes bar series by fill patterns in the plot and legend", () => {
    const { container } = render(<Chart kind="bar" title="Spend by tier" categories={days} series={byTier} />);
    const fills = [1, 2, 3].map(series => container.querySelector(`rect[data-series='${series}']`)?.getAttribute("fill"));
    expect(new Set(fills).size).toBe(3);
    for (const fill of fills) {
      const id = fill?.match(/^url\(#(.+)\)$/)?.[1];
      expect(id && document.getElementById(id)).toHaveAttribute("data-pattern", expect.any(String));
    }
    screen.getAllByRole("listitem").forEach((item, index) => {
      expect(item.querySelector("pattern")).toHaveAttribute("data-pattern", String(index + 1));
      expect(item.querySelector("svg > rect")?.getAttribute("fill")).toContain("legend-");
    });
  });

  it("distinguishes four line series by dash and marker shape, including their legends", () => {
    const four = ["one", "two", "three", "four"].map((name, i) => ({ name, values: [i + 1, i + 2, i + 3] }));
    const { container } = render(<Chart kind="line" title="Spend" categories={days} series={four} />);
    const dashes = ["solid", "8 4", "2 3", "10 3 2 3"];
    const markers = ["square", "circle", "diamond", "triangle"];
    expect([...container.querySelectorAll("g[data-series] > path[data-dash]")].map(path => path.getAttribute("data-dash"))).toEqual(dashes);
    for (let i = 0; i < 4; i++) {
      expect(container.querySelector(`g[data-series='${i + 1}'] [data-marker]`)).toHaveAttribute("data-marker", markers[i]);
    }
    screen.getAllByRole("listitem").forEach((item, index) => {
      expect(item.querySelector("path[data-dash]")).toHaveAttribute("data-dash", dashes[index]);
      expect(item.querySelector("[data-marker]")).toHaveAttribute("data-marker", markers[index]);
    });
  });

  it("thins x-axis labels when they are crowded", () => {
    const many = Array.from({ length: 60 }, (_, i) => `Day ${i + 1}`);
    const { container } = render(
      <Chart kind="line" title="Daily spend" categories={many} series={[{ name: "All", values: many.map((_, i) => i) }]} />,
    );
    const xLabels = [...container.querySelectorAll("svg text")].filter((t) => t.textContent?.startsWith("Day"));
    expect(xLabels.length).toBeGreaterThan(1);
    expect(xLabels.length).toBeLessThan(60);
    expect(screen.getAllByRole("row")).toHaveLength(61);
  });

  it.each([
    ["no categories", [], []],
    ["every value 0", days, [{ name: "strong", values: [0, 0, 0] }]],
  ] as const)("shows the empty text when there are %s", (_, categories, series) => {
    const { container } = render(
      <Chart kind="bar" title="Spend by tier" categories={categories} series={series} empty="No spend this week." />,
    );
    expect(screen.getByRole("figure", { name: "Spend by tier" })).toHaveTextContent("No spend this week.");
    expect(container.querySelector("svg")).toBeNull();
    expect(screen.queryByRole("table")).toBeNull();
  });

  it("shows at most four series and complains in development", () => {
    const error = vi.spyOn(console, "error").mockImplementation(() => {});
    const five = ["a", "b", "c", "d", "e"].map((name, i) => ({ name, values: [i + 1, i + 2] }));
    const { container } = render(<Chart kind="bar" title="Too many" categories={["Mon", "Tue"]} series={five} />);
    expect(error).toHaveBeenCalledWith(expect.stringContaining("5 series"));
    expect(screen.getAllByRole("listitem").map((li) => li.textContent)).toEqual(["a", "b", "c", "d"]);
    expect(screen.queryByRole("columnheader", { name: "e" })).toBeNull();
    expect(container.querySelectorAll("rect[data-series='5']")).toHaveLength(0);
  });

  it("measures its width with ResizeObserver where there is one", () => {
    const observe = vi.fn();
    const disconnect = vi.fn();
    vi.stubGlobal(
      "ResizeObserver",
      class {
        observe = observe;
        disconnect = disconnect;
        unobserve = vi.fn();
      },
    );
    vi.spyOn(HTMLElement.prototype, "getBoundingClientRect").mockReturnValue({ width: 320, height: 144 } as DOMRect);
    const { container, unmount } = render(<Chart kind="bar" title="Spend by role" categories={roles} series={byRole} />);
    expect(observe).toHaveBeenCalled();
    expect(container.querySelector("svg")).toHaveAttribute("width", "320");
    expect(container.querySelector("svg")).toHaveAttribute("height", "144");
    unmount();
    expect(disconnect).toHaveBeenCalled();
    vi.unstubAllGlobals();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <Chart kind="bar" title="Spend by role" categories={roles} series={byRole} unit="tok" />
        <Chart kind="stacked" title="Spend by tier" categories={days} series={byTier} unit="tok" />
        <Chart kind="line" title="Daily spend" categories={days} series={byTier} />
        <Chart kind="bar" title="Nothing yet" categories={[]} series={[]} />
      </>,
    );
    await expectNoA11yViolations(container);
  });

  it("renders its showcase specimen", async () => {
    const { container } = render(<>{chartSpecimens.map((s) => <div key={s.name}>{s.render()}</div>)}</>);
    expect(screen.getAllByRole("figure")).toHaveLength(4);
    expect(screen.getByText("No tokens spent today. Dispatch a spec to start a run.")).toBeInTheDocument();
    await expectNoA11yViolations(container);
  });
});
