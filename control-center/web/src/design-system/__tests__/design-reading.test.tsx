/*
 * Reading a long design before approving it: Disclosure, Markdown's contents,
 * anchors, collapsing and custom code blocks, PlanView's summary density and
 * DesignDecision. Invented example data only.
 */
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { DesignDecision } from "../DesignDecision";
import { Disclosure } from "../Disclosure";
import { Markdown } from "../Markdown";
import { outlineOf, parseMarkdown } from "../markdownParse";
import { PlanView, type PlanUnit } from "../PlanView";

const long = "A sentence that makes the section long enough to collapse. ".repeat(40);

const design = [
  "# Design: gift cards",
  "Intro under the title.",
  "## Summary",
  "Checkout takes a gift card code.",
  "## Changes by file",
  "### `api/total.ts`",
  long,
  "### Summary",
  "A second heading with a repeated name.",
  "## Open questions",
  "1. Can the shared mailbox be used?",
  "## Work plan",
  "```bulletfarm-plan",
  '{"units": []}',
  "```",
].join("\n\n");

describe("Disclosure", () => {
  it("hides its content until the summary is used, and can start open", async () => {
    const user = userEvent.setup();
    const { container } = render(
      <>
        <Disclosure summary="Raw plan">{"{\"units\": []}"}</Disclosure>
        <Disclosure summary="Findings" defaultOpen>
          Acceptance 3 needs a database.
        </Disclosure>
      </>,
    );
    const [closed, open] = container.querySelectorAll("details");
    expect(closed).not.toHaveAttribute("open");
    expect(open).toHaveAttribute("open");
    await user.click(screen.getByText("Raw plan"));
    expect(closed).toHaveAttribute("open");
    await expectNoA11yViolations(container);
  });
});

describe("outlineOf", () => {
  it("gives every heading of the document a unique anchor and skips headings inside lists", () => {
    const outline = outlineOf(parseMarkdown("# A b\n\n- # nested\n\n## A b\n\n## `code` *em*\n\n##"), "doc");
    expect(outline.map((h) => [h.level, h.text, h.id])).toEqual([
      [1, "A b", "doc-a-b"],
      [2, "A b", "doc-a-b-2"],
      [2, "code em", "doc-code-em"],
      [2, "", "doc-section"],
    ]);
  });
});

describe("Markdown for long documents", () => {
  it("sizes headings by their rank in the document, not by their shifted level", () => {
    render(<Markdown source={"# Title\n\n## Section\n\n### Sub\n\n#### Deep"} headingOffset={2} />);
    expect(screen.getByRole("heading", { level: 3, name: "Title" })).toHaveAttribute("data-rank", "1");
    expect(screen.getByRole("heading", { level: 4, name: "Section" })).toHaveAttribute("data-rank", "2");
    expect(screen.getByRole("heading", { level: 5, name: "Sub" })).toHaveAttribute("data-rank", "3");
    expect(screen.getByRole("heading", { level: 6, name: "Deep" })).toHaveAttribute("data-rank", "4");
  });

  it("lists the headings in a contents navigation that moves focus to the heading", async () => {
    const user = userEvent.setup();
    const scroll = vi.fn();
    Element.prototype.scrollIntoView = scroll;
    render(<Markdown source={design} label="Design" toc />);
    const contents = screen.getByRole("navigation", { name: "Contents: Design" });
    const entries = within(contents).getAllByRole("button").map((entry) => entry.textContent);
    expect(entries).toEqual(["Design: gift cards", "Summary", "Changes by file", "api/total.ts", "Summary", "Open questions", "Work plan"]);
    await user.click(screen.getByText("Contents"));
    await user.click(within(contents).getByRole("button", { name: "Open questions" }));
    const heading = screen.getByRole("heading", { name: "Open questions" });
    expect(heading).toHaveFocus();
    expect(heading.id).toMatch(/-open-questions$/);
    expect(scroll).toHaveBeenCalled();
  });

  it("collapses a long section by its heading and reopens it from the contents", async () => {
    const user = userEvent.setup();
    Element.prototype.scrollIntoView = vi.fn();
    render(<Markdown source={design} label="Design" toc collapsible />);
    // Short sections have no button; the long one does, named after its heading.
    expect(screen.queryByRole("button", { name: /Collapse Summary/ })).toBeNull();
    const collapse = screen.getByRole("button", { name: "Collapse Changes by file" });
    expect(collapse).toHaveAttribute("aria-expanded", "true");
    await user.click(collapse);
    const expand = screen.getByRole("button", { name: "Expand Changes by file" });
    expect(expand).toHaveAttribute("aria-expanded", "false");
    expect(screen.getByRole("heading", { name: "api/total.ts", hidden: true })).not.toBeVisible();
    expect(screen.getByRole("heading", { name: "Changes by file" })).toBeVisible();
    const contents = screen.getByRole("navigation", { name: "Contents: Design" });
    await user.click(within(contents).getByRole("button", { name: "api/total.ts" }));
    expect(screen.getByRole("heading", { name: "api/total.ts" })).toBeVisible();
    expect(screen.getByRole("heading", { name: "api/total.ts" })).toHaveFocus();
  });

  it("renders a fence of a known language through renderCode and keeps other code blocks", () => {
    render(
      <Markdown
        source={"```bulletfarm-plan\n{\"units\": []}\n```\n\n```sh\nmake test\n```"}
        renderCode={(block) => (block.lang === "bulletfarm-plan" ? <strong>Plan with {block.text.length} characters</strong> : undefined)}
      />,
    );
    expect(screen.getByText("Plan with 13 characters")).toBeInTheDocument();
    expect(screen.queryByRole("region", { name: "bulletfarm-plan" })).toBeNull();
    expect(screen.getByRole("region", { name: "sh" })).toHaveTextContent("make test");
  });

  it("has no accessibility violations with contents and collapsing", async () => {
    const { container } = render(<Markdown source={design} label="Design" toc collapsible />);
    await expectNoA11yViolations(container);
  });
});

const unit: PlanUnit = {
  id: "access",
  title: "Authorize the export",
  role: "security",
  tester: true,
  surface: ["api/export/**", "tests/export/access", "contracts/export.yaml"],
  acceptance: ["The owner can export.", "Another owner is refused.", "An empty export is a file with a header."],
  securityAcceptance: ["A forged owner id is refused."],
};

describe("PlanView summary density", () => {
  it("counts paths and criteria instead of listing them, and keeps what was not needed closed", async () => {
    const user = userEvent.setup();
    const { container } = render(
      <PlanView
        crew={{ kind: "hands", count: 1 }}
        budget={24000}
        density="summary"
        units={[unit, { id: "web", title: "Download button", surface: "web/export", acceptance: ["One click downloads."] }]}
        notNeeded={[{ what: "Migration", why: "The schema already fits." }]}
      />,
    );
    const plan = screen.getByRole("region", { name: "Plan" });
    expect(plan).toHaveTextContent("Security Hand · independent Tester · 3 paths · starts first");
    expect(plan).toHaveTextContent("3 acceptance criteria · 1 security criterion");
    expect(plan).toHaveTextContent("web/export · starts first");
    expect(plan).toHaveTextContent("1 acceptance criterion");
    expect(screen.queryByRole("list", { name: "Acceptance for access" })).toBeNull();
    expect(screen.getByText("Migration")).not.toBeVisible();
    await user.click(screen.getByText("Not needed (1)"));
    expect(screen.getByText("Migration")).toBeVisible();
    await expectNoA11yViolations(container);
  });

  it("leaves out its own heading when the heading around it names the plan", () => {
    render(<PlanView crew={{ kind: "hands", count: 1 }} units={[unit]} heading="none" />);
    const plan = screen.getByRole("region", { name: "Plan" });
    expect(within(plan).queryByRole("heading", { name: "Plan" })).toBeNull();
    expect(plan).toHaveTextContent("Architect + 1 hand");
  });

  it("joins a list of paths in full density", () => {
    render(<PlanView crew={{ kind: "hands", count: 1 }} units={[unit]} />);
    expect(screen.getByRole("region", { name: "Plan" })).toHaveTextContent("api/export/**, tests/export/access, contracts/export.yaml");
    expect(screen.getByRole("list", { name: "Security acceptance for access" })).toHaveTextContent("A forged owner id is refused.");
  });
});

describe("DesignDecision", () => {
  it("calls out open questions first, then what changes, the review, the revision and the plan", async () => {
    const user = userEvent.setup();
    const { container } = render(
      <DesignDecision
        summary="Checkout takes a **gift card** code."
        openQuestions={"1. **Can the shared mailbox be used?**\n   Without it the end-to-end check cannot run."}
        openQuestionCount={1}
        review={{ verdict: "Passed", tone: "ok", scope: "Covers this revision · 3f9a01c2", summary: "Every criterion can be checked." }}
        returned={{ title: "What sent revision 1 back", body: "Acceptance 3 needs a database." }}
        revision={{ title: "Revision 2", changes: "- Acceptance 3 uses the fake.", note: "No line-by-line comparison is available." }}
        plan={{ crew: { kind: "hands", count: 1 }, budget: 24000, units: [unit] }}
      />,
    );
    const headings = screen.getAllByRole("heading", { level: 3 }).map((h) => h.textContent);
    expect(headings).toEqual(["Open questions (1)", "What changes", "Independent review", "Revision 2", "Plan"]);
    const questions = screen.getByRole("region", { name: "Open questions (1)" });
    expect(questions).toHaveTextContent("Can the shared mailbox be used?");
    expect(questions).toHaveTextContent("approval asks you to confirm");
    expect(screen.getByText("Passed")).toHaveAttribute("data-tone", "ok");
    expect(screen.getByText("Covers this revision · 3f9a01c2")).toBeVisible();
    expect(screen.getByText("Acceptance 3 needs a database.")).not.toBeVisible();
    await user.click(screen.getByText("What sent revision 1 back"));
    expect(screen.getByText("Acceptance 3 needs a database.")).toBeVisible();
    expect(screen.getByText("No line-by-line comparison is available.")).toBeVisible();
    expect(screen.getByRole("region", { name: "Plan" })).toHaveTextContent("3 acceptance criteria · 1 security criterion");
    await expectNoA11yViolations(container);
  });

  it("keeps an approved design's open questions as a record, without asking to read them before approving", () => {
    render(<DesignDecision approved openQuestions="1. Keep the old page?" openQuestionCount={1} />);
    const questions = screen.getByRole("region", { name: "Open questions (1)" });
    expect(questions).toHaveTextContent("The design was approved with this question from the Architect open.");
    expect(questions).not.toHaveTextContent(/before you approve/);
  });

  it("says when the design records no open questions and shows a plan problem in place of the plan", () => {
    render(
      <DesignDecision
        openQuestionCount={0}
        plan={{ crew: { kind: "hands", count: 1 }, units: [unit] }}
        planProblem={<p>The work plan could not be rendered.</p>}
      />,
    );
    expect(screen.getByText(/The design records no open questions/)).toBeVisible();
    expect(screen.queryByRole("region", { name: /Open questions/ })).toBeNull();
    expect(screen.getByText("The work plan could not be rendered.")).toBeVisible();
    expect(screen.queryByRole("region", { name: "Plan" })).toBeNull();
  });
});
