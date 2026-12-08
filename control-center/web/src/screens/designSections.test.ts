import { expect, it } from "vitest";
import { designSections, readDesign } from "./designSections";

const design = `# Design: export records

Run \`bf-run\`, spec \`specs/export/spec.md\`, planning generation 2.

## Revision 2

The reviewer returned one finding: acceptance 3 needed a database.

- Acceptance 3 is now checked with the in-memory store.

## Summary

\`GET /v1/export\` streams the caller's records as CSV.

\`\`\`sh
# Not a heading: it is code
make test
\`\`\`

## Behaviour

### Edge cases

An empty export is a header line.

## Open questions

1. **The profile's build leaves an untracked binary. Fix it before approving,
   or every unit gate fails.**
   - The build writes \`tools/seed/seed\`.
   - No \`.gitignore\` entry covers it.

   Either change below fixes it.

2. Should the export include archived records?

The edge-case decisions follow existing conventions.
`;

it("splits a design into its sections, ignoring headings inside code", () => {
  const sections = designSections(design);
  expect(sections.map(s => [s.level, s.title])).toEqual([
    [1, "Design: export records"],
    [2, "Revision 2"],
    [2, "Summary"],
    [2, "Behaviour"],
    [3, "Edge cases"],
    [2, "Open questions"],
  ]);
  expect(sections.find(s => s.title === "Behaviour")?.body).toBe("### Edge cases\n\nAn empty export is a header line.");
  expect(sections.find(s => s.title === "Summary")?.body).toContain("make test");
});

it("reads the summary, each open question's opening paragraph and the revision account", () => {
  const outline = readDesign(design);
  expect(outline.summary).toMatch(/^`GET \/v1\/export` streams/);
  expect(outline.openQuestions?.items).toEqual([
    "**The profile's build leaves an untracked binary. Fix it before approving, or every unit gate fails.**",
    "Should the export include archived records?",
  ]);
  expect(outline.openQuestions?.body).toContain("The edge-case decisions follow existing conventions.");
  expect(outline.revision).toEqual({ number: 2, body: expect.stringContaining("in-memory store") });
  expect(outline.sectionLevel).toBe(2);
});

it("counts no open questions when the design says there are none", () => {
  for (const body of ["None.", "- None", "No open questions.", "**None.** The spec answers everything.", ""]) {
    expect(readDesign(`# D\n\n## Open questions\n\n${body}\n`).openQuestions?.items).toEqual([]);
  }
});

it("takes a question without a list as one item, and questions under sub-headings by their titles", () => {
  expect(readDesign("## Outstanding questions\n\nCan the mailbox be shared?\nIt is used by tests.\n\nMore text.").openQuestions?.items)
    .toEqual(["Can the mailbox be shared? It is used by tests."]);
  expect(readDesign("## Open questions\n\n### Q1: shared mailbox\n\nWhy.\n\n### Q2: archived records\n").openQuestions?.items)
    .toEqual(["Q1: shared mailbox", "Q2: archived records"]);
});

it("leaves out what the design does not have", () => {
  expect(readDesign("# Only a title\n\nText.")).toEqual({ sectionLevel: 1 });
  expect(readDesign("Text without headings.")).toEqual({ sectionLevel: 2 });
});
