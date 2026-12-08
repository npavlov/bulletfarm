import { expect, it } from "vitest";
import { parseDesign } from "./designPlan";

it("separates the technical design from the final specialist work plan", () => {
  const parsed = parseDesign(`# Export records

Read the existing store and expose one download.

\`\`\`bulletfarm-plan
{
  "schema": 2,
  "token_budget": 24000,
  "units": [
    {
      "id": "access",
      "role": "security",
      "tester": true,
      "title": "Authorize the export",
      "surface": ["commands/export", "tests/export"],
      "acceptance": ["The owner can export records."],
      "security_acceptance": ["Another owner is refused."],
      "needs": []
    },
    {
      "id": "download",
      "role": "fullstack",
      "tester": false,
      "title": "Download the export",
      "surface": ["web/export"],
      "acceptance": ["Records retain their order."],
      "needs": ["access"]
    }
  ],
  "not_needed": [{"work": "Storage migration", "reason": "The current format is sufficient."}]
}
\`\`\`
`);

  expect(parsed.planError).toBeUndefined();
  expect(parsed.document).toBe("# Export records\n\nRead the existing store and expose one download.");
  expect(parsed.plan).toEqual({
    crew: { kind: "hands", count: 2 },
    budget: 24000,
    units: [
      {
        id: "access",
        role: "security",
        tester: true,
        title: "Authorize the export",
        surface: ["commands/export", "tests/export"],
        acceptance: ["The owner can export records."],
        securityAcceptance: ["Another owner is refused."],
        needs: [],
      },
      {
        id: "download",
        role: "fullstack",
        tester: false,
        title: "Download the export",
        surface: ["web/export"],
        acceptance: ["Records retain their order."],
        securityAcceptance: [],
        needs: ["access"],
      },
    ],
    notNeeded: [{ what: "Storage migration", why: "The current format is sufficient." }],
  });
});

it("keeps the schema 1 crew cap when reading an existing plan", () => {
  const source = "# Existing\n\n```bulletfarm-plan\n{\"schema\":1,\"crew\":2,\"units\":[{\"id\":\"one\",\"title\":\"One\",\"surface\":[\"one\"],\"acceptance\":[],\"needs\":[]}]}\n```";
  expect(parseDesign(source).plan?.crew).toEqual({ kind: "hands", count: 2 });
});

it("preserves the raw document and explains an invalid plan", () => {
  const source = "# Design\n\n```bulletfarm-plan\nnot json\n```";
  const parsed = parseDesign(source);
  expect(parsed.document).toBe(source);
  expect(parsed.plan).toBeUndefined();
  expect(parsed.planError).toContain("The work plan could not be rendered");
});
