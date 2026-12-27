import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { ReviewFeedback } from "./ReviewFeedback";

afterEach(() => vi.unstubAllGlobals());

it("reads comments when opened and schedules exactly the chosen ones after confirming", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn().mockResolvedValueOnce(Response.json({
    snapshot: "a".repeat(64), changeUrl: "https://example.invalid/change/4", headSha: "b".repeat(40),
    comments: [
      { id: "gitlab-note:1", author: "River", body: "Preserve empty results.", path: "src/search", line: 42 },
      { id: "gitlab-note:2", author: "Leaf", body: "Explain the heading." },
    ],
  })).mockResolvedValueOnce(Response.json({ phase: "planning" }));
  vi.stubGlobal("fetch", fetch);
  const started = vi.fn();
  renderWithToasts(<ReviewFeedback run="demo-4" title="Search" onStarted={started} />);
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-4/review-feedback", expect.anything());
  const apply = await screen.findByRole("button", { name: "Send selected to rework…" });
  expect(apply).toBeDisabled();
  expect(screen.getByText("bbbbbbb")).toBeVisible();
  await user.click(screen.getByRole("checkbox", { name: "Preserve empty results." }));
  await user.click(apply);
  expect(fetch).toHaveBeenCalledTimes(1);
  expect(screen.getByRole("dialog", { name: "Send to rework?" })).toHaveTextContent("Preserve empty results.");
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/runs/demo-4/review-feedback", expect.objectContaining({
    method: "POST", body: JSON.stringify({ snapshot: "a".repeat(64), comments: ["gitlab-note:1"] }),
  }));
  expect(started).toHaveBeenCalledOnce();
  expect(await screen.findByText("One comment sent to rework for Search.")).toBeVisible();
});

it("reads the comments again when one changed since the read, and keeps the choices still there", async () => {
  const user = userEvent.setup();
  const feedback = (snapshot: string, comments: object[]) => Response.json({
    snapshot: snapshot.repeat(64), changeUrl: "https://example.invalid/change/4", headSha: "b".repeat(40), comments });
  const kept = { id: "gitlab-note:1", author: "River", body: "Preserve empty results." };
  const fetch = vi.fn()
    .mockResolvedValueOnce(feedback("a", [kept, { id: "gitlab-note:2", author: "Leaf", body: "Explain the heading." }]))
    .mockResolvedValueOnce(Response.json({ error: "invalid_feedback",
      message: "Could not send the selected feedback to rework: review feedback changed; read it again before applying." }, { status: 409 }))
    .mockResolvedValueOnce(feedback("c", [kept, { id: "gitlab-note:3", author: "Leaf", body: "Rename the heading." }]))
    .mockResolvedValueOnce(Response.json({ phase: "implementing" }));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<ReviewFeedback run="demo-4" title="Search" onStarted={() => undefined} />);
  await user.click(await screen.findByRole("checkbox", { name: "Preserve empty results." }));
  await user.click(screen.getByRole("checkbox", { name: "Explain the heading." }));
  await user.click(screen.getByRole("button", { name: "Send selected to rework…" }));
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  const dialog = screen.getByRole("dialog", { name: "Send to rework?" });
  expect(await within(dialog).findByText(/review feedback changed/)).toBeVisible();
  await user.click(within(dialog).getByRole("button", { name: "Read feedback again" }));
  expect(await screen.findByRole("checkbox", { name: "Rename the heading." })).not.toBeChecked();
  expect(screen.getByRole("checkbox", { name: "Preserve empty results." })).toBeChecked();
  expect(screen.queryByRole("dialog")).toBeNull();
  await user.click(screen.getByRole("button", { name: "Send selected to rework…" }));
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/runs/demo-4/review-feedback", expect.objectContaining({
    body: JSON.stringify({ snapshot: "c".repeat(64), comments: ["gitlab-note:1"] }),
  }));
});

const finding = (id: string, claim: string, posted: boolean) => ({ id, reviewId: "rv-1", claim, posted, severity: "high", confidence: "high",
  path: "src/search", line: 42, side: "new", impact: "Requests loop.", evidence: "Read it.", suggestedFix: "Check the limit." });

function withFindings() {
  return vi.fn().mockResolvedValueOnce(Response.json({
    snapshot: "a".repeat(64), changeUrl: "https://example.invalid/change/4", headSha: "b".repeat(40),
    comments: [{ id: "gitlab-note:1", author: "Bot", body: "High: The limit is ignored.", findingId: "rv-1:1" }],
    findings: [finding("rv-1:1", "The limit is ignored.", true), finding("rv-1:2", "The total is wrong.", false)],
  })).mockResolvedValueOnce(Response.json({ phase: "implementing" }));
}

it("sends findings that were never posted to one agent, with a note and a changed criterion", async () => {
  const user = userEvent.setup();
  const fetch = withFindings();
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<ReviewFeedback run="demo-4" title="Search" full onStarted={() => undefined}
    criteria={[{ criterion: "Read a value", unit: "io", criterionState: "verified" }]} />);
  await user.click(await screen.findByRole("checkbox", { name: "The total is wrong." }));
  expect(screen.getByText(/Only recorded here/)).toBeVisible();
  // The comment the review posted for the first finding is not offered twice.
  expect(screen.queryByRole("checkbox", { name: "High: The limit is ignored." })).toBeNull();
  await user.click(screen.getByRole("button", { name: "Send selected to rework…" }));
  const dialog = screen.getByRole("dialog", { name: "Send to rework?" });
  expect(dialog).toHaveTextContent(/Choose the full round when the change needs a new or different unit/);
  await user.type(within(dialog).getByRole("textbox", { name: /Note/ }), "Keep the default.");
  await user.click(within(dialog).getByRole("checkbox", { name: "This changes an acceptance criterion" }));
  await user.click(within(dialog).getByRole("button", { name: "Send to rework" }));
  // Saying that a criterion changes and naming none is not sent as no change.
  expect(within(dialog).getByText("Choose each criterion you change and enter its new text.")).toBeVisible();
  expect(fetch).toHaveBeenCalledTimes(1);
  await user.click(within(dialog).getByRole("checkbox", { name: "Read a value" }));
  const text = within(dialog).getByRole("textbox", { name: /New text of: Read a value/ });
  await user.click(within(dialog).getByRole("button", { name: "Send to rework" }));
  expect(within(dialog).getByText("Choose each criterion you change and enter its new text.")).toBeVisible();
  expect(fetch).toHaveBeenCalledTimes(1);
  await user.clear(text);
  await user.type(text, "Read two values");
  await user.click(within(dialog).getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/runs/demo-4/review-feedback", expect.objectContaining({
    body: JSON.stringify({ snapshot: "a".repeat(64), comments: [], findings: ["rv-1:2"], note: "Keep the default.", light: true,
      criteria: [{ original: "Read a value", changed: "Read two values" }] }),
  }));
});

it("sends findings to the full round when it is chosen", async () => {
  const user = userEvent.setup();
  const fetch = withFindings();
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<ReviewFeedback run="demo-4" full onStarted={() => undefined} />);
  await user.click(await screen.findByRole("checkbox", { name: "The limit is ignored." }));
  await user.click(screen.getByRole("button", { name: "Send selected to rework…" }));
  await user.click(screen.getByRole("radio", { name: "Full round" }));
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/runs/demo-4/review-feedback", expect.objectContaining({
    body: JSON.stringify({ snapshot: "a".repeat(64), comments: [], findings: ["rv-1:1"] }),
  }));
});
