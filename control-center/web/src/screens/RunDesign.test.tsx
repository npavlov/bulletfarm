import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { RunDesign } from "./RunDesign";

afterEach(() => vi.unstubAllGlobals());

const reviewed = (sha: string) => ({ sha256: sha, review_design_sha256: sha, design_reviewed_sha256: sha, design_review_verdict: "pass" });

it("saves changes with the reviewed digest, starts their review and offers no approval until it passes", async () => {
  let state: Record<string, unknown> = { run_id: "bf-run", phase: "awaiting_approval", plan_generation: 1, content: "# First design", ...reviewed("initial-sha") };
  const fetch = vi.fn(async (_url: string, init: RequestInit) => {
    if (init.method === "PUT") {
      const edit = JSON.parse(String(init.body));
      expect(edit.sha256).toBe("initial-sha");
      state = { ...state, phase: "reviewing", content: edit.content, sha256: "revised-sha", review_design_sha256: "revised-sha", design_reviewed_sha256: "", design_review_verdict: "" };
    }
    return Response.json(state);
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  expect(await screen.findByRole("button", { name: "Approve design" })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Edit design" }));
  const field = screen.getByRole("textbox", { name: "Design Markdown" });
  await user.clear(field);
  await user.type(field, "# Revised design");
  await user.click(screen.getByRole("button", { name: "Save design…" }));
  // Saving starts a new design review, which spends tokens: the confirmation says so before anything is written.
  expect(fetch.mock.calls.some(([, init]) => init?.method === "PUT")).toBe(false);
  const save = screen.getByRole("dialog", { name: "Save the design?" });
  expect(save).toHaveTextContent(/independent design review of it starts at once and spends tokens/);
  await user.click(within(save).getByRole("button", { name: "Save and start review" }));
  expect(await screen.findByText("Design for bf-run saved. An independent design review has started.")).toBeVisible();
  expect(screen.getByRole("heading", { name: "Revised design", hidden: true })).toBeInTheDocument();
  expect(screen.getByText("In design review")).toHaveAttribute("data-tone", "wait");
  expect(screen.queryByRole("button", { name: "Approve design" })).toBeNull();
});

it("approves a reviewed design after confirming", async () => {
  let phase = "awaiting_approval";
  const fetch = vi.fn(async (url: string) => {
    if (url.endsWith("/approve")) phase = "implementing";
    return Response.json({ run_id: "bf-run", phase, plan_generation: 1, content: "# Reviewed design", ...reviewed("reviewed-sha") });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  await user.click(await screen.findByRole("button", { name: "Approve design" }));
  expect(fetch.mock.calls.some(([url]) => url === "/api/v1/runs/bf-run/approve")).toBe(false);
  const confirm = screen.getByRole("dialog", { name: "Approve the design?" });
  expect(confirm).toHaveTextContent(/spends tokens/);
  await user.click(within(confirm).getByRole("button", { name: "Approve and start" }));
  expect(await screen.findByText("Approved")).toHaveAttribute("data-tone", "ok");
  expect(screen.getByText("Design for bf-run approved. Implementation starts.")).toBeVisible();
  expect(fetch.mock.calls.some(([url]) => url === "/api/v1/runs/bf-run/approve")).toBe(true);
});

it("keeps the reviewed design when a save is refused and says why", async () => {
  const fetch = vi.fn(async (_url: string, init: RequestInit) => init.method === "PUT"
    ? Response.json({ error: "design_rejected", message: "Could not save the design: security_acceptance requires the security role.",
      detail: "design: exit status 1\ndesign: plan: security_acceptance requires the security role" }, { status: 400 })
    : Response.json({ run_id: "bf-run", phase: "awaiting_approval", plan_generation: 1, content: "# Reviewed design", ...reviewed("reviewed-sha") }));
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  await user.click(await screen.findByRole("button", { name: "Edit design" }));
  const field = screen.getByRole("textbox", { name: "Design Markdown" });
  await user.clear(field);
  await user.type(field, "# Invalid plan");
  await user.click(screen.getByRole("button", { name: "Save design…" }));
  await user.click(within(screen.getByRole("dialog", { name: "Save the design?" })).getByRole("button", { name: "Save and start review" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("Could not save the design: security_acceptance requires the security role.");
  // The operator's edit stays in the editor; the saved design is still the reviewed one.
  expect(screen.getByRole("textbox", { name: "Design Markdown" })).toHaveValue("# Invalid plan");
  await user.click(screen.getByRole("button", { name: "Discard edits and reload" }));
  expect(await screen.findByRole("button", { name: "Approve design" })).toBeVisible();
  expect(screen.queryByRole("textbox", { name: "Design Markdown" })).toBeNull();
});

it("offers a review, not approval, for a revision that has not passed review", async () => {
  let state: Record<string, unknown> = { run_id: "bf-run", phase: "awaiting_approval", plan_generation: 1, content: "# Edited design",
    sha256: "edited-sha", review_design_sha256: "earlier-sha", design_reviewed_sha256: "earlier-sha", design_review_verdict: "pass" };
  const fetch = vi.fn(async (_url: string, init: RequestInit) => {
    if (init.method === "PUT") {
      expect(JSON.parse(String(init.body))).toEqual({ content: "# Edited design", sha256: "edited-sha" });
      state = { ...state, phase: "reviewing", review_design_sha256: "edited-sha", design_reviewed_sha256: "", design_review_verdict: "" };
    }
    return Response.json(state);
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  expect(await screen.findByText(/has not passed independent review, so it cannot be approved yet/)).toBeVisible();
  expect(screen.getByText("Covers an earlier revision · earlier-")).toBeVisible();
  expect(screen.queryByRole("button", { name: "Approve design" })).toBeNull();
  await user.click(screen.getByRole("button", { name: "Start review…" }));
  const dialog = screen.getByRole("dialog", { name: "Review this revision?" });
  expect(dialog).toHaveTextContent(/spends tokens/);
  expect(fetch.mock.calls.some(([, init]) => init?.method === "PUT")).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Start review" }));
  expect(await screen.findByText("An independent design review of bf-run has started.")).toBeVisible();
  expect(screen.getByText("In design review")).toHaveAttribute("data-tone", "wait");
  expect(screen.queryByRole("button", { name: "Approve design" })).toBeNull();
});

it("opens the document when there is no decision summary to read", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ run_id: "bf-run", phase: "implementing", plan_generation: 1, content: "# First design", sha256: "a" })));
  renderWithToasts(<RunDesign run="bf-run" />);
  expect((await screen.findByText("Read the full design (1 line)")).closest("details")).toHaveAttribute("open");
});

it("renders the technical document and its work plan as separate views", async () => {
  const content = `# Export design

Use the existing repository.

\`\`\`bulletfarm-plan
{"schema":2,"token_budget":12000,"units":[{"id":"export","role":"fullstack","tester":true,"title":"Export records","surface":["commands/export"],"acceptance":["Records retain their order."],"needs":[]}],"not_needed":[{"work":"Migration","reason":"The schema already fits."}]}
\`\`\``;
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({
    run_id: "bf-run",
    phase: "awaiting_approval",
    content,
    sha256: "reviewed-sha",
    plan_generation: 1,
    design_review_verdict: "passed",
    design_reviewed_sha256: "reviewed-sha",
    design_review_summary: "Unit ownership, dependencies and acceptance criteria passed.",
  })));
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  // The decision summary is shown; the full document waits behind a closed disclosure.
  const reader = (await screen.findByText("Read the full design (7 lines)")).closest("details") as HTMLElement;
  expect(reader).not.toHaveAttribute("open");
  expect(screen.getByRole("heading", { name: "Export design", hidden: true })).not.toBeVisible();
  await user.click(screen.getByText("Read the full design (7 lines)"));
  expect(screen.getByRole("heading", { name: "Export design" })).toBeVisible();
  expect(screen.getByText("Passed")).toHaveAttribute("data-tone", "ok");
  expect(screen.getByText("Covers this revision · reviewed")).toBeVisible();
  expect(screen.getByText("Unit ownership, dependencies and acceptance criteria passed.")).toBeVisible();
  expect(screen.getByText(/The design records no open questions/)).toBeVisible();
  const decision = screen.getByRole("region", { name: "Decision" });
  const summary = within(decision).getByRole("region", { name: "Plan" });
  expect(summary).toHaveTextContent("Fullstack Hand · independent Tester · 1 path · starts first");
  expect(summary).toHaveTextContent("1 acceptance criterion");
  const document = screen.getByRole("region", { name: "Design document" });
  const plan = within(document).getByRole("region", { name: "Plan" });
  expect(plan).toHaveTextContent("Fullstack Hand · independent Tester · commands/export");
  expect(plan).toHaveTextContent("Records retain their order.");
  expect(plan).toHaveTextContent("Migration");
  // The plan block is a section of the document, listed in its contents, with the raw JSON behind a disclosure.
  const contents = within(document).getByRole("navigation", { name: "Contents: Technical design document" });
  expect(within(contents).getAllByRole("button").map(entry => entry.textContent)).toEqual(["Export design", "Work plan"]);
  const raw = within(document).getByRole("region", { name: "bulletfarm-plan", hidden: true });
  expect(raw).not.toBeVisible();
  await user.click(within(document).getByText("The plan as written (JSON)"));
  expect(raw).toBeVisible();
  expect(raw).toHaveTextContent(/"token_budget":12000/);
});

it("lists a design's own Work plan heading once, with the plan under it and no second Plan heading", async () => {
  const content = `# Export design

## Summary

Stream the caller's records as CSV.

## Open questions

1. Keep the old export page?

## Work plan

\`\`\`bulletfarm-plan
{"schema":2,"token_budget":12000,"units":[{"id":"export","role":"fullstack","tester":true,"title":"Export records","surface":["commands/export"],"acceptance":["Records retain their order."],"needs":[]}],"not_needed":[]}
\`\`\``;
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({
    run_id: "bf-run", phase: "implementing", content, sha256: "reviewed-sha", plan_generation: 1,
    design_review_verdict: "passed", design_reviewed_sha256: "reviewed-sha",
  })));
  renderWithToasts(<RunDesign run="bf-run" />);
  const document = await screen.findByRole("region", { name: "Design document" });
  const contents = within(document).getByRole("navigation", { name: "Contents: Technical design document" });
  expect(within(contents).getAllByRole("button").map(entry => entry.textContent)).toEqual(["Export design", "Summary", "Open questions", "Work plan"]);
  expect(within(document).getAllByRole("heading", { name: "Work plan" })).toHaveLength(1);
  const plan = within(document).getByRole("region", { name: "Plan" });
  expect(within(plan).queryByRole("heading", { name: "Plan" })).toBeNull();
  // Approved: the open questions are a record now, not a step before approving.
  const questions = screen.getByRole("region", { name: "Open questions (1)" });
  expect(questions).toHaveTextContent("The design was approved with this question from the Architect open.");
  expect(questions).not.toHaveTextContent(/before you approve/);
});

it("calls out open questions and approves only after the operator confirms reading them", async () => {
  const content = `# Export design

## Summary

Stream the caller's records as CSV.

## Open questions

1. **The build leaves an untracked binary. Fix it before approving.**
   Every unit gate fails otherwise.
`;
  const fetch = vi.fn(async (url: string) => Response.json({
    run_id: "bf-run",
    phase: url.endsWith("/approve") ? "implementing" : "awaiting_approval",
    content,
    ...reviewed("reviewed-sha"),
    plan_generation: 1,
  }));
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  const questions = await screen.findByRole("region", { name: "Open questions (1)" });
  expect(questions).toHaveTextContent("The build leaves an untracked binary. Fix it before approving.");
  expect(screen.getByRole("region", { name: "What changes" })).toHaveTextContent("Stream the caller's records as CSV.");
  await user.click(screen.getByRole("button", { name: "Approve design" }));
  const dialog = screen.getByRole("dialog", { name: "Approve the design?" });
  expect(dialog).toHaveTextContent("The design leaves one open question:");
  expect(within(dialog).getByRole("listitem")).toHaveTextContent("The build leaves an untracked binary. Fix it before approving.");
  await user.click(within(dialog).getByRole("button", { name: "Approve and start" }));
  expect(within(dialog).getByRole("checkbox")).toHaveAccessibleDescription("Confirm that you have read the open question.");
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/approve"))).toBe(false);
  await user.click(within(dialog).getByRole("checkbox", { name: /I have read the open question/ }));
  await user.click(within(dialog).getByRole("button", { name: "Approve and start" }));
  expect(await screen.findByText("Design for bf-run approved. Implementation starts.")).toBeVisible();
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/approve"))).toBe(true);
});

it("shows what sent the previous revision back and the design's own account of the change", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({
    run_id: "bf-run",
    phase: "awaiting_approval",
    content: "# Export design\n\n## Revision 2\n\nAcceptance 3 now uses the in-memory store.\n\n## Open questions\n\nNone.\n",
    sha256: "new-sha",
    plan_generation: 2,
    design_review_verdict: "pass",
    design_reviewed_sha256: "new-sha",
    design_review_reason: "Acceptance 3 needs a database the unit cannot start.",
  })));
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  const decision = await screen.findByRole("region", { name: "Decision" });
  const revision = await within(decision).findByRole("region", { name: "Revision 2" });
  expect(revision).toHaveTextContent("Acceptance 3 now uses the in-memory store.");
  expect(revision).toHaveTextContent("Earlier revisions are not stored, so a line-by-line comparison is not available.");
  await user.click(screen.getByText("What sent revision 1 back"));
  expect(screen.getByText("Acceptance 3 needs a database the unit cannot start.")).toBeVisible();
  expect(screen.getByText(/The design records no open questions/)).toBeVisible();
});

it("includes the operator note when returning a design", async () => {
  const fetch = vi.fn(async (url: string, init: RequestInit) => {
    if (url.endsWith("/send-back")) expect(JSON.parse(String(init.body))).toEqual({ note: "Specify ordering" });
    return Response.json({ run_id: "bf-run", phase: "awaiting_approval", content: "# Design", plan_generation: 1 });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  await user.click(await screen.findByRole("button", { name: "Send back…" }));
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/send-back"))).toBe(false);
  await user.type(screen.getByRole("textbox", { name: /Revision note \(optional\)/ }), "Specify ordering");
  await user.click(screen.getByRole("button", { name: "Send back" }));
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/send-back"))).toBe(true);
  expect(await screen.findByText("Design for bf-run sent back to the Architect.")).toBeVisible();
});

it("can return the design without a note", async () => {
  let phase = "awaiting_approval";
  const fetch = vi.fn(async (url: string, init: RequestInit) => {
    if (url.endsWith("/send-back")) {
      expect(JSON.parse(String(init.body))).toEqual({ note: "" });
      phase = "replanning";
    }
    return Response.json({ run_id: "bf-run", phase, content: "# Design", plan_generation: 2 });
  });
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<RunDesign run="bf-run" />);
  await userEvent.click(await screen.findByRole("button", { name: "Send back…" }));
  await userEvent.click(screen.getByRole("button", { name: "Send back" }));
  expect(await screen.findByText("Architect revising")).toHaveAttribute("data-tone", "wait");
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/send-back"))).toBe(true);
});

it("explains a design that does not exist yet instead of leaving the tab blank", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ run_id: "bf-run", phase: "unavailable", design_path: "", plan_generation: 0 })));
  renderWithToasts(<RunDesign run="bf-run" />);
  expect(await screen.findByRole("heading", { name: "No design yet" })).toBeVisible();
});

it("keeps the decision dialog open with the server's reason when approval fails", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url.endsWith("/approve")
    ? Response.json({ error: "design_rejected", message: "The design changed since it was reviewed.",
      detail: "gc bulletfarm approve: exit status 1\ndesign: digest mismatch" }, { status: 400 })
    : Response.json({ run_id: "bf-run", phase: "awaiting_approval", content: "# Design", ...reviewed("a"), plan_generation: 1 })));
  const user = userEvent.setup();
  renderWithToasts(<RunDesign run="bf-run" />);
  await user.click(await screen.findByRole("button", { name: "Approve design" }));
  await user.click(screen.getByRole("button", { name: "Approve and start" }));
  const dialog = screen.getByRole("dialog", { name: "Approve the design?" });
  const alert = await within(dialog).findByRole("alert");
  expect(alert).toHaveTextContent("The design changed since it was reviewed.");
  expect(within(alert).getByText(/digest mismatch/)).not.toBeVisible();
  await user.click(within(alert).getByText("Technical details"));
  expect(within(alert).getByText(/digest mismatch/)).toBeVisible();
});
