import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Button, Logo, OrderCard, PixelIcon, pixelIconNames, RunCard } from "..";

describe("Logo", () => {
  it("draws the mark at whole-number scales", () => {
    render(<Logo variant="mark" scale={2} />);
    const logo = screen.getByRole("img", { name: "Bullet Farm" });
    expect(logo).toHaveAttribute("width", "64");
    expect(logo).toHaveAttribute("viewBox", "0 0 32 32");
    expect(logo).toHaveAttribute("shape-rendering", "crispEdges");
  });

  it("draws the lockup with its first word in the text colour, so one lockup fits both themes", () => {
    const { container } = render(<Logo variant="lockup" />);
    const svg = container.querySelector("svg") as SVGElement;
    expect(svg).toHaveAttribute("width", "108");
    const themed = [...svg.querySelectorAll("path")].filter((p) => p.getAttribute("fill") === "currentColor");
    expect(themed).toHaveLength(1);
    expect(svg.querySelectorAll("path").length).toBeGreaterThan(5);
  });

  it("draws the favicon, and can be decorative", () => {
    const { container } = render(<Logo variant="favicon" decorative />);
    const svg = container.querySelector("svg") as SVGElement;
    expect(svg).toHaveAttribute("viewBox", "0 0 16 16");
    expect(svg).toHaveAttribute("aria-hidden", "true");
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        <Logo variant="lockup" scale={2} />
        <Logo variant="mark" decorative />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("PixelIcon", () => {
  it("has the track and interface icons from brand/", () => {
    expect(pixelIconNames).toEqual(
      expect.arrayContaining(["architect", "witness", "guzzoline", "close", "check", "chevron-down", "copy", "alert"]),
    );
  });

  it("takes every colour from currentColor, and track icons from their token", () => {
    const { container } = render(
      <>
        <PixelIcon name="architect" size="lg" label="Architect" />
        <PixelIcon name="close" />
        <PixelIcon name="witness" color="inherit" />
      </>,
    );
    const [architect, close, witness] = [...container.querySelectorAll("svg")];
    expect(architect).toHaveAttribute("data-color", "architect");
    expect(architect).toHaveAttribute("data-size", "lg");
    expect(close).not.toHaveAttribute("data-color");
    expect(witness).not.toHaveAttribute("data-color");
    for (const path of container.querySelectorAll("path")) expect(path).toHaveAttribute("fill", "currentColor");
    expect(screen.getByRole("img", { name: "Architect" })).toBe(architect);
    expect(close).toHaveAttribute("aria-hidden", "true");
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <>
        {pixelIconNames.map((name) => (
          <PixelIcon key={name} name={name} label={name} />
        ))}
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("RunCard", () => {
  it("shows the run's title, id, crew, tokens, state and units", async () => {
    const { container } = render(
      <RunCard
        title="Passwordless sign-in"
        runId="run 0413"
        crew="Architect + 3 hands"
        tokens={21904}
        tone="wait"
        status="awaiting approval"
        segments={["ok", "wait", "idle"]}
        nextAction={{ currentStep: "Design review", waitingFor: "Operator approval", advanceBy: "Approve or revise the reviewed plan" }}
        actions={<Button size="sm">Review plan</Button>}
      />,
    );
    const card = screen.getByRole("article", { name: "Passwordless sign-in, awaiting approval" });
    expect(card).toHaveTextContent("run 0413 · Architect + 3 hands · 21,904 tok");
    expect(screen.getByText("awaiting approval")).toHaveAttribute("data-tone", "wait");
    expect(screen.getByRole("img", { name: "Units: 1 done, 1 in motion, 1 not started" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Review plan" })).toBeInTheDocument();
    expect(card).toHaveTextContent("Current step");
    expect(card).toHaveTextContent("Design review");
    expect(card).toHaveTextContent("Operator approval");
    expect(card).toHaveTextContent("Approve or revise the reviewed plan");
    await expectNoA11yViolations(container);
  });

  it("leaves out what it is not given", () => {
    render(<RunCard title="Export" runId="run 0412" tone="ok" status="harvested" />);
    expect(screen.getByText("run 0412")).toBeInTheDocument();
    expect(screen.queryByRole("img")).not.toBeInTheDocument();
  });
});

describe("OrderCard", () => {
  it("shows the repository, forge, mode and filters, and switches review", async () => {
    const onEnabledChange = vi.fn();
    render(
      <OrderCard
        repo="acme/storefront"
        forge="GitHub"
        mode="post"
        enabled
        onEnabledChange={onEnabledChange}
        filters={["target: main", "skip drafts"]}
      />,
    );
    const card = screen.getByRole("article", { name: "Review order for acme/storefront" });
    expect(card).toHaveTextContent("GitHub");
    expect(card).toHaveTextContent("posts comments");
    expect(screen.getByRole("list", { name: "Filters" }).children).toHaveLength(2);
    const sw = screen.getByRole("switch", { name: "Review acme/storefront" });
    expect(sw).toBeChecked();
    await userEvent.click(sw);
    expect(onEnabledChange).toHaveBeenCalledWith(false);
  });

  it("marks report-only and says when there are no filters", async () => {
    const { container } = render(
      <OrderCard repo="acme/billing" forge="GitLab" mode="report" enabled={false} filters={[]} />,
    );
    expect(screen.getByText("report-only")).toHaveAttribute("data-tone", "idle");
    expect(screen.getByText(/every new merge request is reviewed/)).toBeInTheDocument();
    expect(screen.getByRole("switch")).not.toBeChecked();
    await expectNoA11yViolations(container);
  });
});
