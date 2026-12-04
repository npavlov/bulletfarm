import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { Diff } from "../Diff";
import { countChanges, parsePatch } from "../diffParse";
import { Markdown } from "../Markdown";
import { parseInline, parseMarkdown, safeHref } from "../markdownParse";
import { contentSpecimens } from "../showcase/specimens-content";

describe("parseMarkdown", () => {
  it("reads headings, closing hashes and a heading without a space as a paragraph", () => {
    expect(parseMarkdown("# Title ##\n###### Six\n#hashtag")).toEqual([
      { type: "heading", level: 1, children: [{ type: "text", text: "Title" }] },
      { type: "heading", level: 6, children: [{ type: "text", text: "Six" }] },
      { type: "paragraph", children: [{ type: "text", text: "#hashtag" }] },
    ]);
  });

  it("joins soft line breaks and splits paragraphs on blank lines", () => {
    expect(parseMarkdown("one\ntwo\n\nthree")).toEqual([
      { type: "paragraph", children: [{ type: "text", text: "one two" }] },
      { type: "paragraph", children: [{ type: "text", text: "three" }] },
    ]);
  });

  it("keeps fenced code verbatim, with its language, and runs an unclosed fence to the end", () => {
    expect(parseMarkdown("```ts\nconst a = **1**;\n  <b>x</b>\n```\n~~~\nopen")).toEqual([
      { type: "code", lang: "ts", text: "const a = **1**;\n  <b>x</b>" },
      { type: "code", lang: "", text: "open" },
    ]);
  });

  it("nests lists by indentation and reads tasks", () => {
    const [list] = parseMarkdown("- [x] done\n- [ ] open\n  1. first\n  2. second\n- plain");
    expect(list).toMatchObject({ type: "list", ordered: false, tight: true });
    if (list?.type !== "list") throw new Error("not a list");
    expect(list.items.map((item) => item.task)).toEqual(["done", "open", null]);
    expect(list.items[1]?.children[1]).toMatchObject({ type: "list", ordered: true, start: 1 });
  });

  it("starts an ordered list at its first number and marks a list with blank lines loose", () => {
    const [list] = parseMarkdown("3. three\n\n4. four");
    expect(list).toMatchObject({ type: "list", ordered: true, start: 3, tight: false });
  });

  it("reads a pipe table with alignment and pads short rows", () => {
    const [table] = parseMarkdown("| a | b | c |\n|:--|:-:|--:|\n| 1 | 2 |\n| x \\| y | | z |");
    expect(table).toMatchObject({ type: "table", align: ["left", "center", "right"] });
    if (table?.type !== "table") throw new Error("not a table");
    expect(table.rows[0]?.[2]).toEqual([]);
    expect(table.rows[1]?.[0]).toEqual([{ type: "text", text: "x | y" }]);
  });

  it("reads rules, quotes and does not take a rule for a list", () => {
    expect(parseMarkdown("- - -\n***\n> quoted\nlazy")).toEqual([
      { type: "rule" },
      { type: "rule" },
      { type: "quote", children: [{ type: "paragraph", children: [{ type: "text", text: "quoted lazy" }] }] },
    ]);
  });
});

describe("parseInline", () => {
  it("reads code, strong, emphasis and escapes", () => {
    expect(parseInline("`a*b*` **bold** *it* _it_ \\*not\\*")).toEqual([
      { type: "code", text: "a*b*" },
      { type: "text", text: " " },
      { type: "strong", children: [{ type: "text", text: "bold" }] },
      { type: "text", text: " " },
      { type: "em", children: [{ type: "text", text: "it" }] },
      { type: "text", text: " " },
      { type: "em", children: [{ type: "text", text: "it" }] },
      { type: "text", text: " *not*" },
    ]);
  });

  it("leaves snake_case, lone stars and unclosed markers as text", () => {
    expect(parseInline("snake_case_name 2 * 3 **open `tick")).toEqual([
      { type: "text", text: "snake_case_name 2 * 3 **open `tick" },
    ]);
  });

  it("nests emphasis inside strong", () => {
    expect(parseInline("**a *b* c**")).toEqual([
      {
        type: "strong",
        children: [
          { type: "text", text: "a " },
          { type: "em", children: [{ type: "text", text: "b" }] },
          { type: "text", text: " c" },
        ],
      },
    ]);
  });

  it("makes safe links and marks external ones", () => {
    expect(parseInline("[docs](https://example.com/a_(b)) [up](../plan.md \"Plan\") [top](#plan)")).toEqual([
      { type: "link", href: "https://example.com/a_(b)", external: true, children: [{ type: "text", text: "docs" }] },
      { type: "text", text: " " },
      { type: "link", href: "../plan.md", external: false, children: [{ type: "text", text: "up" }] },
      { type: "text", text: " " },
      { type: "link", href: "#plan", external: false, children: [{ type: "text", text: "top" }] },
    ]);
  });

  it("turns unsafe links into their text", () => {
    expect(parseInline("[click](javascript:alert(1)) [x](data:text/html,hi)")).toEqual([
      { type: "text", text: "click x" },
    ]);
  });
});

describe("safeHref", () => {
  it.each(["https://example.com", "http://example.com", "mailto:ops@example.com", "#plan", "docs/spec.md", "/runs/0413", "?tab=plan"])(
    "allows %s",
    (href) => expect(safeHref(href)).toBe(href),
  );

  it.each(["javascript:alert(1)", "JavaScript:alert(1)", "java\tscript:alert(1)", " javascript:x", "data:text/html,x", "vbscript:x", "file:///etc/passwd", ""])(
    "refuses %j",
    (href) => expect(safeHref(href)).toBeNull(),
  );
});

describe("Markdown", () => {
  it("shifts headings by the offset and caps them at h6", () => {
    const { rerender } = render(<Markdown source={"# Spec\n## Plan\n###### Deep"} />);
    expect(screen.getByRole("heading", { level: 2, name: "Spec" })).toBeInTheDocument();
    expect(screen.getByRole("heading", { level: 3, name: "Plan" })).toBeInTheDocument();
    expect(screen.getByRole("heading", { level: 6, name: "Deep" })).toBeInTheDocument();
    rerender(<Markdown source={"# Spec"} headingOffset={0} />);
    expect(screen.getByRole("heading", { level: 1, name: "Spec" })).toBeInTheDocument();
  });

  it("shows raw HTML and a script tag as text", () => {
    const { container } = render(<Markdown source={'<script>alert("x")</script>\n\n<img src=x onerror=alert(1)>'} />);
    expect(container.querySelector("script")).toBeNull();
    expect(container.querySelector("img")).toBeNull();
    expect(screen.getByText('<script>alert("x")</script>')).toBeInTheDocument();
    expect(screen.getByText("<img src=x onerror=alert(1)>")).toBeInTheDocument();
  });

  it("renders a javascript: link as plain text", () => {
    const { container } = render(<Markdown source="Do not [click me](javascript:alert(1))." />);
    expect(container.querySelector("a")).toBeNull();
    expect(screen.getByText("Do not click me.")).toBeInTheDocument();
  });

  it("opens external links in a new tab and says so", () => {
    render(<Markdown source="See [the guide](https://example.com/guide) and [the plan](#plan)." />);
    const external = screen.getByRole("link", { name: /^the guide.*example\.com.*opens in a new tab/ });
    expect(external).toHaveAttribute("target", "_blank");
    expect(external).toHaveAttribute("rel", "noopener noreferrer");
    const anchor = screen.getByRole("link", { name: "the plan" });
    expect(anchor).toHaveAttribute("href", "#plan");
    expect(anchor).not.toHaveAttribute("target");
  });

  it("renders code in a focusable well named by its language, unique per block", () => {
    render(<Markdown source={"```sh\nmake test\n```\n\n```\na\n```\n\n```\nb\n```"} />);
    expect(screen.getByRole("region", { name: "sh" })).toHaveAttribute("tabindex", "0");
    expect(screen.getByRole("region", { name: "sh" })).toHaveTextContent("make test");
    expect(screen.getByRole("region", { name: "Code" })).toBeInTheDocument();
    expect(screen.getByRole("region", { name: "Code 2" })).toBeInTheDocument();
  });

  it("renders task items as boxes with words, not checkboxes", () => {
    render(<Markdown source={"- [x] Write the migration\n- [ ] Add the endpoint"} />);
    expect(screen.queryByRole("checkbox")).toBeNull();
    const [done, open] = screen.getAllByRole("listitem");
    expect(done).toHaveTextContent("done Write the migration");
    expect(done?.querySelector("svg")).not.toBeNull();
    expect(open).toHaveTextContent("not done Add the endpoint");
    expect(open?.querySelector("svg")).toBeNull();
  });

  it("renders nested and ordered lists", () => {
    render(<Markdown source={"1. one\n2. two\n   - inner\n"} />);
    const lists = screen.getAllByRole("list");
    expect(lists[0]?.tagName).toBe("OL");
    expect(lists[1]?.tagName).toBe("UL");
    expect(within(lists[1] as HTMLElement).getByText("inner")).toBeInTheDocument();
  });

  it("renders a table in a scroll region named after its heading", () => {
    render(<Markdown source={"## Units\n\n| Unit | Tokens |\n|---|--:|\n| api | 1,200 |"} />);
    const region = screen.getByRole("region", { name: "Table: Units" });
    expect(region).toHaveAttribute("tabindex", "0");
    const table = within(region).getByRole("table", { name: "Table: Units" });
    expect(within(table).getByRole("columnheader", { name: "Tokens" })).toHaveAttribute("data-align", "right");
    expect(within(table).getByRole("cell", { name: "1,200" })).toBeInTheDocument();
  });

  it("is an article when it has a label", () => {
    render(<Markdown source="Hello" label="Spec: checkout" />);
    expect(screen.getByRole("article", { name: "Spec: checkout" })).toBeInTheDocument();
  });

  it("has no accessibility violations", async () => {
    const { container } = render(
      <Markdown
        label="Spec"
        source={[
          "# Gift cards",
          "Pay with a **gift card** at checkout. See [the guide](https://example.com).",
          "> Keep the old flow working.",
          "## Plan",
          "| Unit | Hands |",
          "|---|:-:|",
          "| api | 1 |",
          "- [x] Schema",
          "- [ ] Endpoint",
          "  - nested `code`",
          "---",
          "```ts",
          "export const total = 1;",
          "```",
        ].join("\n")}
      />,
    );
    await expectNoA11yViolations(container);
  });
});

const patch = [
  "diff --git a/src/cart.ts b/src/cart.ts",
  "index 3b18e51..a9c2f0d 100644",
  "--- a/src/cart.ts",
  "+++ b/src/cart.ts",
  "@@ -1,4 +1,5 @@ export function total()",
  " const a = 1;",
  "-const b = 2;",
  "+const b = 3;",
  "+const c = 4;",
  "",
  " return a;",
  "@@ -20 +21 @@",
  "-old",
  "+new",
  "\\ No newline at end of file",
  "",
].join("\n");

describe("parsePatch", () => {
  it("skips headers and reads hunks with numbered, typed lines", () => {
    const hunks = parsePatch(patch);
    expect(hunks).toHaveLength(2);
    expect(hunks[0]).toMatchObject({ oldStart: 1, oldLines: 4, newStart: 1, newLines: 5, section: "export function total()" });
    expect(hunks[0]?.lines).toEqual([
      { kind: "context", text: "const a = 1;", oldNumber: 1, newNumber: 1 },
      { kind: "del", text: "const b = 2;", oldNumber: 2 },
      { kind: "add", text: "const b = 3;", newNumber: 2 },
      { kind: "add", text: "const c = 4;", newNumber: 3 },
      { kind: "context", text: "", oldNumber: 3, newNumber: 4 },
      { kind: "context", text: "return a;", oldNumber: 4, newNumber: 5 },
    ]);
    expect(hunks[1]).toMatchObject({ oldStart: 20, oldLines: 1, newStart: 21, newLines: 1 });
    expect(hunks[1]?.lines).toEqual([
      { kind: "del", text: "old", oldNumber: 20 },
      { kind: "add", text: "new", newNumber: 21 },
      { kind: "note", text: "No newline at end of file" },
    ]);
    expect(countChanges(hunks)).toEqual({ added: 3, removed: 2 });
  });

  it("reads lines that look like headers inside a hunk as content", () => {
    const hunks = parsePatch("@@ -1,2 +1,1 @@\n--- a/x\n-++ b\n+ok\n");
    expect(hunks[0]?.lines.map((l) => [l.kind, l.text])).toEqual([
      ["del", "-- a/x"],
      ["del", "++ b"],
      ["add", "ok"],
    ]);
  });

  it("returns no hunks for an empty patch", () => {
    expect(parsePatch("")).toEqual([]);
    expect(parsePatch("diff --git a/x b/x\nsimilarity index 100%\n")).toEqual([]);
  });
});

describe("Diff", () => {
  it("shows the path, status, counts in words and the lines", () => {
    render(<Diff path="src/cart.ts" patch={patch} />);
    expect(screen.getByRole("button", { name: "src/cart.ts" })).toHaveAttribute("aria-expanded", "true");
    expect(screen.getByText("modified")).toHaveAttribute("data-tone", "idle");
    expect(screen.getByText("3 added, 2 removed")).toBeInTheDocument();
    const table = screen.getByRole("table", { name: "Changes to src/cart.ts" });
    expect(screen.getByRole("region", { name: "Changes to src/cart.ts" })).toHaveAttribute("tabindex", "0");
    expect(within(table).getAllByText("added")).toHaveLength(3);
    expect(within(table).getAllByText("removed")).toHaveLength(2);
    expect(within(table).getByText("@@ -1,4 +1,5 @@ export function total()")).toBeInTheDocument();
    expect(within(table).getByText("No newline at end of file")).toBeInTheDocument();
    const added = within(table).getByText("const c = 4;").closest("tr");
    expect(added).toHaveAttribute("data-kind", "add");
    expect(added).toHaveTextContent("3+added");
  });

  it("collapses and opens from the header button", async () => {
    const user = userEvent.setup();
    const onCollapsedChange = vi.fn();
    render(<Diff path="src/cart.ts" patch={patch} onCollapsedChange={onCollapsedChange} />);
    const toggle = screen.getByRole("button", { name: "src/cart.ts" });
    await user.click(toggle);
    expect(toggle).toHaveAttribute("aria-expanded", "false");
    expect(screen.queryByRole("table")).toBeNull();
    expect(onCollapsedChange).toHaveBeenCalledWith(true);
    await user.click(toggle);
    expect(screen.getByRole("table")).toBeInTheDocument();
  });

  it("starts a large diff collapsed, above a threshold that can be set", () => {
    const { rerender } = render(<Diff path="big.ts" patch={patch} collapseAbove={5} />);
    expect(screen.getByRole("button", { name: "big.ts" })).toHaveAttribute("aria-expanded", "false");
    expect(screen.getByText(/Large diff: 9 lines/)).toBeInTheDocument();
    rerender(<Diff path="big.ts" patch={patch} collapsed={false} />);
    expect(screen.getByRole("table")).toBeInTheDocument();
  });

  it("shows added, deleted and renamed files with their words", () => {
    render(
      <>
        <Diff path="src/new.ts" status="added" patch={"@@ -0,0 +1 @@\n+x\n"} />
        <Diff path="src/old.ts" status="deleted" patch={"@@ -1 +0,0 @@\n-x\n"} />
        <Diff path="src/b.ts" oldPath="src/a.ts" status="renamed" patch="" />
      </>,
    );
    expect(screen.getByText("added", { selector: "span[data-tone]" })).toHaveAttribute("data-tone", "ok");
    expect(screen.getByText("deleted")).toHaveAttribute("data-tone", "bad");
    expect(screen.getByText("renamed")).toHaveAttribute("data-tone", "idle");
    expect(screen.getByRole("button", { name: "src/a.ts renamed to src/b.ts" })).toBeInTheDocument();
    expect(screen.getByText("No changes to the file's lines.")).toBeInTheDocument();
  });

  it("shows a message for a binary file", () => {
    render(<Diff path="assets/logo.png" status="added" patch="" binary />);
    expect(screen.getByText("Binary file: no lines to show.")).toBeInTheDocument();
    expect(screen.queryByRole("table")).toBeNull();
    expect(screen.queryByText(/added,/)).toBeNull();
  });

  it("has no accessibility violations, open, collapsed and binary", async () => {
    const { container } = render(
      <>
        <Diff path="src/cart.ts" patch={patch} />
        <Diff path="src/big.ts" patch={patch} defaultCollapsed />
        <Diff path="logo.png" patch="" binary status="added" />
      </>,
    );
    await expectNoA11yViolations(container);
  });
});

describe("content specimens", () => {
  it.each(contentSpecimens.map((s) => [s.name, s] as const))("renders %s without accessibility violations", async (_, specimen) => {
    const { container } = render(<>{specimen.render()}</>);
    expect(container.firstChild).not.toBeNull();
    await expectNoA11yViolations(container);
  });

  it("counts the changes of the sample modified file", () => {
    render(<>{contentSpecimens.find((s) => s.name === "Diff")?.render()}</>);
    expect(screen.getByText("8 added, 3 removed")).toBeInTheDocument();
  });
});
