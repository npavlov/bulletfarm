import { act, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useEffect, useState } from "react";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { RunDetail } from "./RunDetail";
import { RUNS_VIEW_STORAGE_KEY } from "./runPreferences";

/** Re-renders the run view from the hash, as App does. */
function Harness() {
  const [hash, setHash] = useState(window.location.hash);
  useEffect(() => {
    const onChange = () => setHash(window.location.hash);
    window.addEventListener("hashchange", onChange);
    return () => window.removeEventListener("hashchange", onChange);
  }, []);
  const [, , id = "", view = "progress"] = hash.replace(/^#/, "").split("/");
  return <RunDetail key={id} id={id} view={view} />;
}

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  window.history.replaceState(null, "", "/");
});

const feature = {
  id: "expens-a91", kind: "feature", title: "Feature: invoice-export-csv", status: "open", owned: true, progress: { closed: 0, total: 0 },
  source: "specs/invoice-export-csv", target: "main", createdAt: "2026-12-08T09:00:00Z",
};
const approval = {
  run: feature, units: [], flow: "full", mode: "manual", phase: "awaiting_approval", baseCommit: "f0d67ba0123456789",
  nextAction: { state: "waiting", currentStep: "Design approval", waitingFor: "Operator approval of the reviewed design",
    advanceBy: "Operator: approve the design or send it back", lastTransition: "Recorded state: Awaiting approval", lastTransitionAt: new Date(Date.now() - 4 * 60_000).toISOString() },
};
const askedQuestions = { run_id: "expens-a91", phase: "planning", flow: "full", mode: "ask", state: "answered", role: "architect", path: "q.md",
  questions: [{ id: "q1", question: "Keep the limit?", why: "Paging.", default: "Yes", answer: "Yes", answer_source: "default" }] };

const branch = { runId: "expens-a91", target: "main", behind: 0, worktree: true, changeState: "open", profileChange: "same",
  update: { available: false, reason: "it already contains the latest main" }, localBuild: { available: true } };

function stub(detail: object, extra?: (url: string, init?: RequestInit) => Response | undefined) {
  const fetch = vi.fn(async (url: string, init?: RequestInit) => extra?.(url, init)
    ?? (url.endsWith("/update") ? Response.json(branch) : url.endsWith("/questions") ? Response.json(askedQuestions) : Response.json(detail)));
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

it("heads the run with a back control to the list as it was left, a trail, its state and a meta line", async () => {
  window.localStorage.setItem(RUNS_VIEW_STORAGE_KEY, "tab=active&type=feature");
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub(approval);
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("heading", { level: 1, name: "invoice-export-csv" })).toBeVisible();
  expect(screen.getByRole("link", { name: "Back to Runs" })).toHaveAttribute("href", "#/runs?tab=active&type=feature");
  const trail = screen.getByRole("navigation", { name: "Breadcrumb" });
  expect(within(trail).getByRole("link", { name: "Runs" })).toHaveAttribute("href", "#/runs?tab=active&type=feature");
  expect(within(trail).getByText("invoice-export-csv")).toHaveAttribute("aria-current", "page");
  expect(screen.getAllByText("Awaiting approval")[0]).toHaveAttribute("data-tone", "wait");
  expect(screen.getAllByText("Manual approval")[0]).toBeVisible();
  expect(screen.getAllByText("expens-a91")[0]?.tagName).toBe("CODE");
  expect(screen.getByText(/target main/)).toHaveTextContent("target main @ f0d67ba");
  expect(screen.queryByText(/awaiting_approval/)).toBeNull();
});

it("states what happens next and offers the operator's step in the header and the Next strip", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub(approval);
  renderWithToasts(<Harness />);
  const strip = await screen.findByText("The reviewed design waits for your approval.");
  const banner = strip.closest("[role=status]") as HTMLElement;
  expect(banner).toHaveTextContent("Next");
  expect(banner).toHaveAttribute("data-density", "compact");
  expect(banner).toHaveTextContent("Advances: You: approve it or send it back to the Architect");
  expect(banner).toHaveTextContent(/recorded 4 min ago/);
  expect(banner).not.toHaveTextContent(/Last confirmed/);
  expect(within(banner).getAllByRole("link")).toHaveLength(1);
  expect(within(banner).getByRole("link", { name: "Review design" })).toHaveAttribute("href", "#/runs/expens-a91/design");
  const reviews = screen.getAllByRole("link", { name: "Review design" });
  expect(reviews).toHaveLength(2);
  expect(reviews[0]).toHaveAttribute("data-tone", "primary");
  expect(screen.queryByText(/Gas City confirms/)).toBeNull();
});

const forgeError = "final gate unavailable: bulletfarm: forge: BULLETFARM_FORGE_REPO must be owner/name (GitHub) or group[/subgroup]/project (GitLab), got ''";
const failedIntegrate = {
  ...approval, phase: "implementing", run: { ...feature, progress: { closed: 0, total: 0 } },
  units: [{ id: "expens-a91-unit-filter", runId: "expens-a91", status: "closed", title: "Filter by status", type: "task", implementationRole: "security", tester: true }],
  stages: [
    { id: "implement", label: "Implement", state: "done", detail: "1/1 units" },
    { id: "test", label: "Test", state: "done", detail: "1/1 units" },
    { id: "integrate", label: "Integrate", state: "failed", detail: `integrate failed after 3 of 3 attempts: ${forgeError}` },
    { id: "draft", label: "Draft", state: "pending" },
  ],
  gates: [1, 2, 3].map(attempt => ({ id: `it-${attempt}-gate`, step: "integrate", attempt, status: "closed", outcome: "error",
    stdout: "[]", stderr: `gc bd: answering from the rig "demo" store\n== services/api\nok  example.invalid/api 1.2s\n${forgeError}\n` })),
  nextAction: {
    state: "blocked", currentStep: "Integrate failed",
    waitingFor: `The integrate step failed after 3 of 3 attempts: ${forgeError}`,
    advanceBy: "Operator: read the gate error and fix its cause; no attempt remains, so abort the run and dispatch the spec again",
    lastTransition: "Step integrate failed", lastTransitionAt: new Date(Date.now() - 60 * 60_000).toISOString(),
    failure: { step: "integrate", attempts: 3, maxAttempts: 3, error: forgeError, gateId: "it-3-gate", failedAt: new Date(Date.now() - 60 * 60_000).toISOString() },
  },
};

it("reports a failed step in one line with its gate error behind a disclosure and one action", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub(failedIntegrate);
  renderWithToasts(<Harness />);
  const line = await screen.findByText(`Integrate failed after 3 of 3 attempts: ${forgeError}`);
  const banner = line.closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveAttribute("data-density", "compact");
  expect(banner).toHaveTextContent("Failed");
  expect(banner).toHaveTextContent("Advances: You: fix the cause, then abort the run and dispatch the spec again");
  expect(banner).toHaveTextContent(/failed 1 h ago/);
  expect(banner).not.toHaveTextContent(/implementing/i);
  expect(screen.getAllByText("Step failed")[0]).toHaveAttribute("data-tone", "bad");
  expect(within(banner).getAllByRole("button").map(button => button.textContent)).toEqual(["Abort run…"]);
  // The gate's error is behind a closed inline disclosure; no retry is offered for a finished workflow.
  const disclosure = within(banner).getByText("Gate error, attempt 3").closest("details") as HTMLElement;
  expect(disclosure).not.toHaveAttribute("open");
  await user.click(within(banner).getByText("Gate error, attempt 3"));
  expect(disclosure).toHaveAttribute("open");
  expect(within(disclosure).getByRole("log", { name: "Gate output, attempt 3" })).toHaveTextContent("BULLETFARM_FORGE_REPO");
  expect(within(disclosure).queryByRole("button", { name: "Retry gate…" })).toBeNull();
  await user.click(within(banner).getByRole("button", { name: "Abort run…" }));
  expect(screen.getByRole("dialog", { name: "Abort this run?" })).toBeVisible();
});

const publishOffer = { resumeStep: "publish", spendsTokens: false, summary: "Resume runs the publication gate again on the verified run branch. No agent works." };
const failedPublication = {
  ...failedIntegrate,
  nextAction: { ...failedIntegrate.nextAction, resume: publishOffer,
    advanceBy: "Operator: read the gate error and fix its cause, then resume the run; resuming publishes the verified work with no agent" },
};

it("offers Resume for a failed step it can continue, confirming what it does and that it spends no tokens", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const fetch = stub(failedPublication, (url, init) => init?.method === "POST" && url.endsWith("/resume")
    ? Response.json({ run_id: "expens-a91", phase: "implementing", design_path: "", plan_generation: 1, resumed: "publish", resumed_step: "integrate",
      spends_tokens: false, summary: "the publication gate runs again on the verified run branch; no agent works" })
    : undefined);
  renderWithToasts(<Harness />);
  const line = await screen.findByText(`Integrate failed after 3 of 3 attempts: ${forgeError}`);
  const banner = line.closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: You: fix the cause, then resume the run to publish the verified work");
  expect(within(banner).getAllByRole("button").map(button => button.textContent)).toEqual(["Resume…"]);
  // Abort stays in the More menu.
  await user.click(screen.getByRole("button", { name: "More actions for invoice-export-csv" }));
  expect(screen.getByRole("menuitem", { name: "Abort run…" })).toBeVisible();
  await user.keyboard("{Escape}");
  await user.click(within(banner).getByRole("button", { name: "Resume…" }));
  const dialog = screen.getByRole("dialog", { name: "Resume this run?" });
  expect(dialog).toHaveTextContent(publishOffer.summary);
  expect(dialog).toHaveTextContent("This spends no tokens");
  expect(dialog).toHaveTextContent(/Fix the cause the gate error names first/);
  expect(fetch).not.toHaveBeenCalledWith("/api/v1/runs/expens-a91/resume", expect.anything());
  await user.click(within(dialog).getByRole("button", { name: "Resume run" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/expens-a91/resume", { method: "POST" });
  expect(await screen.findByText("Resumed invoice-export-csv. Now the publication gate runs again on the verified run branch; no agent works.")).toBeVisible();
  expect(screen.queryByRole("dialog", { name: "Resume this run?" })).toBeNull();
});

it("keeps the resume dialog open with the refusal when the run cannot be resumed", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub(failedPublication, (url, init) => init?.method === "POST" && url.endsWith("/resume")
    ? Response.json({ error: "dispatch_rejected", message: "Could not resume run expens-a91: the run branch moved from its verified revision." }, { status: 400 })
    : undefined);
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("button", { name: "Resume…" }));
  const dialog = screen.getByRole("dialog", { name: "Resume this run?" });
  await user.click(within(dialog).getByRole("button", { name: "Resume run" }));
  expect(await within(dialog).findByText(/the run branch moved from its verified revision/)).toBeVisible();
});

it("offers Resume for a feature dispatch recorded but did not start, stating that it spends tokens", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const offer = { resumeStep: "start", spendsTokens: true, summary: "Resume finishes starting the run from its recorded spec, flow and starting commit; its agents then start work." };
  const fetch = stub({ ...approval, phase: "preparing", nextAction: { state: "waiting", currentStep: "Preparing",
    waitingFor: "Dispatch to start the run's first workflow; none exists yet",
    advanceBy: "Dispatch; if it stopped, Operator: resume the run to finish starting it, or abort it", resume: offer } },
  (url, init) => init?.method === "POST" && url.endsWith("/resume")
    ? Response.json({ run_id: "expens-a91", phase: "planning", design_path: "", plan_generation: 1, resumed: "start", summary: "the run started from its recorded settings" })
    : undefined);
  renderWithToasts(<Harness />);
  const line = await screen.findByText(/The run was recorded but has not started yet/);
  const banner = line.closest("[role=status]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: Dispatch; if it stopped, you: resume the run or abort it");
  await user.click(within(banner).getByRole("button", { name: "Resume…" }));
  const dialog = screen.getByRole("dialog", { name: "Resume this run?" });
  expect(dialog).toHaveTextContent(offer.summary);
  expect(dialog).toHaveTextContent("This spends tokens");
  expect(dialog).toHaveTextContent("The run keeps its recorded spec, flow and starting commit.");
  await user.click(within(dialog).getByRole("button", { name: "Resume run" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/expens-a91/resume", { method: "POST" });
  expect(await screen.findByText(/Resumed invoice-export-csv\./)).toBeVisible();
});

it("offers retry and skip with the gate error while the failed attempt still has a control", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const gates = failedIntegrate.gates.map(gate => gate.attempt === 3 ? { ...gate, controlId: "it-3" } : gate);
  stub({ ...failedIntegrate, gates });
  renderWithToasts(<Harness />);
  const banner = (await screen.findByText(/Integrate failed after 3 of 3 attempts/)).closest("[role=alert]") as HTMLElement;
  expect(within(banner).getByRole("button", { name: "Retry gate…" })).toBeInTheDocument();
  expect(within(banner).getByRole("button", { name: "Skip gate…" })).toBeInTheDocument();
});

it("does not say an agent is working when no session holds the step", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub({ ...approval, phase: "implementing", stages: [{ id: "integrate", label: "Integrate", state: "current" }],
    nextAction: { state: "active", currentStep: "Implementing", waitingFor: "Gas City to start the next step; no agent session holds one", advanceBy: "Gas City",
      lastTransitionAt: new Date(Date.now() - 60 * 60_000).toISOString() } });
  renderWithToasts(<Harness />);
  const line = await screen.findByText("Integrate waits for Gas City to start the next step; no agent session holds one.");
  const banner = line.closest("[role=status]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: Gas City");
  expect(banner).not.toHaveTextContent(/ago/);
  expect(screen.queryByText(/hands are implementing/i)).toBeNull();
});

it("names the role at work when an agent session holds the step", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub({ ...approval, phase: "implementing", nextAction: { state: "active", currentStep: "Implement", holder: "session-4",
    waitingFor: "Security is writing checkout-recovery", advanceBy: "Security, session session-4; Gas City confirms the transition" } });
  renderWithToasts(<Harness />);
  const line = await screen.findByText("Security is writing checkout-recovery.");
  const banner = line.closest("[role=status]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: Security");
  expect(banner).not.toHaveTextContent("session-4");
});

it("shows only the tabs whose data exists for a feature, in a fixed order", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub({ ...approval, runningAgents: 2, proposalUrl: "https://github.com/example/widgets/pull/9", gates: [
    { id: "g1", step: "test", unit: "api", attempt: 2, status: "open", controlId: "iteration-2" },
  ] });
  renderWithToasts(<Harness />);
  const tabs = await screen.findByRole("tablist", { name: "Run views" });
  await vi.waitFor(() => expect(within(tabs).getAllByRole("tab").length).toBeGreaterThan(1));
  expect(within(tabs).getAllByRole("tab").map(tab => tab.textContent)).toEqual([
    "Progress", "Agents2", "Questions", "Design & approval", "Verification1", "Changed files", "Tokens & time", "Local build", "QA", "Draft & feedback", "Terminal",
  ]);
});

it("shows the run's tabs with its detail, before the questions read answers", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const stages = [
    { id: "questions", label: "Questions", state: "done", detail: "1 asked" },
    { id: "design", label: "Design", state: "waiting", detail: "revision 1" },
  ];
  // The questions read never answers.
  vi.stubGlobal("fetch", vi.fn((url: string) => url.endsWith("/questions") ? new Promise<Response>(() => {}) : Promise.resolve(Response.json({ ...approval, stages }))));
  renderWithToasts(<Harness />);
  const tabs = await screen.findByRole("tablist", { name: "Run views" });
  await vi.waitFor(() => expect(within(tabs).getAllByRole("tab").length).toBeGreaterThan(1));
  expect(within(tabs).getAllByRole("tab").map(tab => tab.textContent)).toEqual([
    "Progress", "Agents", "Questions", "Design & approval", "Verification", "Changed files", "Tokens & time", "Local build", "Terminal",
  ]);
});

it("hides design and draft tabs for a direct run and falls back to Progress for a tab it does not have", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91/design");
  stub({ ...approval, flow: "direct", phase: "implementing", nextAction: undefined }, url => url.endsWith("/questions")
    ? Response.json({ ...askedQuestions, state: "none", questions: [] }) : undefined);
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("tab", { name: "Progress", selected: true })).toBeVisible();
  await vi.waitFor(() => expect(screen.getByRole("tab", { name: "Verification" })).toBeVisible());
  expect(screen.queryByRole("tab", { name: /Design/ })).toBeNull();
  expect(screen.queryByRole("tab", { name: "Questions" })).toBeNull();
  expect(screen.queryByRole("tab", { name: "QA" })).toBeNull();
  expect(screen.getByRole("heading", { name: "Units" })).toBeVisible();
  expect(screen.getByText("Solo is implementing the spec.")).toBeVisible();
});

it("keeps old bookmarks: changes opens Changed files", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91/changes");
  stub(approval, url => url.endsWith("/changes") ? Response.json({ runId: "expens-a91", state: "empty", baseCommit: "abc", worktree: "/tmp/w", files: [] }) : undefined);
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("tab", { name: "Changed files", selected: true })).toBeVisible();
  expect(await screen.findByRole("heading", { name: "No changes" })).toBeVisible();
});

it("switches tabs through the URL and resolves a pending gate from the header", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub({ ...approval, phase: "implementing", nextAction: { ...approval.nextAction, currentStep: "Gate test", state: "waiting" }, gates: [
    { id: "g1", step: "test", unit: "sync-api", attempt: 2, status: "open", controlId: "iteration-2" },
  ] });
  renderWithToasts(<Harness />);
  expect(await screen.findByText('The test gate for unit sync-api stopped at attempt 2 and waits for you.')).toBeVisible();
  expect(screen.getAllByText("Gate decision")[0]).toHaveAttribute("data-tone", "bad");
  await user.click(screen.getAllByRole("link", { name: "Resolve gate" })[0] as HTMLElement);
  expect(window.location.hash).toBe("#/runs/expens-a91/verification");
  expect(await screen.findByRole("tab", { name: "Verification 1", selected: true })).toBeVisible();
  expect(screen.queryByRole("link", { name: "Resolve gate" })).toBeNull();
  expect(screen.getByRole("button", { name: "Retry gate…" })).toBeVisible();
});

it("answers questions from the header and moves the run on", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const waiting = { ...askedQuestions, state: "waiting", questions: [{ id: "q1", question: "Keep the limit?", why: "Paging.", default: "Yes" }] };
  const fetch = stub({ ...approval, phase: "awaiting_answers", nextAction: { ...approval.nextAction, currentStep: "Clarifying questions" } }, url =>
    url.endsWith("/answers") ? Response.json({ ...waiting, state: "answered" }) : url.endsWith("/questions") ? Response.json(waiting) : undefined);
  renderWithToasts(<Harness />);
  expect(await screen.findByText("The Architect asked clarifying questions and waits for your answers.")).toBeVisible();
  await vi.waitFor(() => expect(screen.getByRole("tab", { name: "Questions 1" })).toBeVisible());
  await user.click(screen.getAllByRole("button", { name: "Answer questions" })[0] as HTMLElement);
  await user.click(within(screen.getByRole("dialog", { name: "Answer questions" })).getByRole("button", { name: "Accept all defaults" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/expens-a91/answers", expect.objectContaining({ method: "POST" }));
  expect(await screen.findByText("Answers sent. The Architect continues.")).toBeVisible();
});

it("corrects an answer from the header while the run takes a correction", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const open = { ...askedQuestions, phase: "awaiting_approval", can_correct: true };
  const fetch = stub(approval, url => url.endsWith("/corrections") ? Response.json({ ...open, phase: "planning" })
    : url.endsWith("/questions") ? Response.json(open) : undefined);
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("button", { name: "Correct…" }));
  const dialog = within(screen.getByRole("dialog", { name: "Correct answers or spec" }));
  expect(dialog.getByText(/goes back to the Architect at once/)).toBeVisible();
  await user.type(dialog.getByRole("textbox", { name: /Something else to follow/ }), "Rows are capped.");
  await user.click(dialog.getByRole("button", { name: "Record correction" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/expens-a91/corrections", expect.objectContaining({ method: "POST" }));
  expect(await screen.findByText("Correction recorded in questions.md.")).toBeVisible();
});

it("aborts from the More menu only after naming the run and what is kept", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const fetch = stub(approval, (_url, init) => init?.method === "POST" ? Response.json({ runId: "expens-a91", track: "pipeline", stoppedSessions: [], retainedWorktrees: [] }) : undefined);
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("button", { name: "More actions for invoice-export-csv" }));
  await user.click(screen.getByRole("menuitem", { name: "Abort run…" }));
  const dialog = screen.getByRole("dialog", { name: "Abort this run?" });
  expect(dialog).toHaveTextContent("Abort invoice-export-csv?");
  expect(dialog).toHaveTextContent(/are kept/);
  await user.click(within(dialog).getByRole("button", { name: "Abort run" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/expens-a91/abort", { method: "POST" });
  expect(await screen.findByText("Aborted invoice-export-csv.")).toBeVisible();
});

it("offers the draft, QA and rework for a harvested feature, each confirming first", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const fetch = stub({ ...approval, run: { ...feature, status: "closed" }, phase: "draft", proposalUrl: "https://github.com/example/widgets/pull/9",
    nextAction: { state: "completed", currentStep: "Draft", waitingFor: "", advanceBy: "" } });
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("link", { name: /Open draft/ })).toHaveAttribute("href", "https://github.com/example/widgets/pull/9");
  expect(screen.getAllByText("Harvested")[0]).toHaveAttribute("data-tone", "ok");
  expect(screen.getByText("Finished. The draft pull or merge request is published.")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "More actions for invoice-export-csv" }));
  expect(screen.queryByRole("menuitem", { name: "Abort run…" })).toBeNull();
  await user.keyboard("{Escape}");
  await user.click(screen.getByRole("button", { name: "Start AI Manual QA…" }));
  expect(screen.getByRole("dialog", { name: "Start AI Manual QA?" })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Cancel" }));
  await user.click(screen.getByRole("button", { name: "Rework…" }));
  expect(screen.getByRole("dialog", { name: "Rework" })).toBeVisible();
  expect(fetch.mock.calls.some(([, init]) => init?.method === "POST")).toBe(false);
});

const harvested = { ...approval, run: { ...feature, status: "closed" }, phase: "draft", proposalUrl: "https://github.com/example/widgets/pull/9",
  nextAction: { state: "completed", currentStep: "Draft", waitingFor: "", advanceBy: "" } };

it("updates a harvested run from its target branch after a confirmation that names the token cost", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const behind = { ...branch, behind: 3, profileChange: "incoming", update: { available: true } };
  let refuse = true;
  const fetch = stub(harvested, (url, init) => !url.endsWith("/update") ? undefined
    : init?.method !== "POST" ? Response.json(behind)
      : refuse ? Response.json({ error: "update_refused", message: "Could not update the run: its change is already merged." }, { status: 409 })
        : Response.json({ runId: "expens-a91", phase: "updating", target: "main", targetCommit: "abc", behind: 3, merge: "clean", spendsTokens: false, summary: "main merged cleanly" }));
  renderWithToasts(<Harness />);
  expect(await screen.findByText("3 commits behind main; an update brings in the newly approved project profile")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Update from main…" }));
  const dialog = screen.getByRole("dialog", { name: "Update from main?" });
  expect(dialog).toHaveTextContent(/can spend tokens: when main conflicts with the run, the Integrator resolves/);
  expect(dialog).toHaveTextContent(/newly approved project profile/);
  expect(fetch.mock.calls.some(([, init]) => init?.method === "POST")).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Update from main" }));
  expect(await within(dialog).findByText("Could not update the run: its change is already merged.")).toBeVisible();
  refuse = false;
  await user.click(within(dialog).getByRole("button", { name: "Update from main" }));
  expect(await screen.findByText("Updating invoice-export-csv: main merged cleanly.")).toBeVisible();
  expect(screen.queryByRole("dialog")).toBeNull();
});

it("offers no update and no local build once the change is merged, and says why", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub(harvested, url => url.endsWith("/update") ? Response.json({ runId: "expens-a91", target: "main", worktree: true, changeState: "merged",
    update: { available: false, reason: "its change is already merged" },
    localBuild: { available: false, reason: "its change is merged; run the project from main instead" } })
    : url.endsWith("/environment") ? Response.json({ runId: "expens-a91", state: "stopped", log: "", message: "", url: "" }) : undefined);
  renderWithToasts(<Harness />);
  expect(await screen.findByText("It cannot be updated: its change is already merged")).toBeVisible();
  expect(screen.queryByRole("button", { name: /Update from/ })).toBeNull();
  await act(async () => { window.location.hash = "/runs/expens-a91/environment"; });
  expect(await screen.findByText("This run's local build cannot start: its change is merged; run the project from main instead.")).toBeVisible();
  expect(screen.queryByRole("button", { name: "Start local build" })).toBeNull();
});

it("reads the branch of a finished run only", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const fetch = stub(approval);
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("heading", { level: 1, name: "invoice-export-csv" })).toBeVisible();
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/update"))).toBe(false);
});

it("keeps the last read run on screen, marked stale, when a refresh fails", async () => {
  vi.useFakeTimers({ shouldAdvanceTime: false });
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  let fail = false;
  vi.stubGlobal("fetch", vi.fn(async (url: string) => fail ? Response.json({ message: "Service unavailable" }, { status: 503 })
    : Response.json(url.endsWith("/questions") ? askedQuestions : approval)));
  renderWithToasts(<Harness />);
  await act(async () => { await vi.runOnlyPendingTimersAsync(); });
  expect(screen.getByRole("heading", { level: 1, name: "invoice-export-csv" })).toBeVisible();
  fail = true;
  await act(async () => { vi.advanceTimersByTime(15_000); });
  await act(async () => { await Promise.resolve(); });
  expect(screen.getByRole("alert")).toHaveTextContent("Showing the run as last read. Service unavailable");
  expect(screen.getByText(/^Stale since/)).toBeVisible();
  expect(screen.getByRole("heading", { name: "Units" })).toBeVisible();
});

/** A stand-in for the browser's EventSource that a test drives by hand. */
class FakeEventSource {
  static last?: FakeEventSource;
  readyState = 0;
  onopen: (() => void) | null = null;
  onerror: (() => void) | null = null;
  private handlers = new Map<string, (() => void)[]>();
  constructor(readonly url: string) { FakeEventSource.last = this; }
  addEventListener(type: string, handler: () => void) { this.handlers.set(type, [...(this.handlers.get(type) ?? []), handler]); }
  close() { this.readyState = 2; }
  open() { this.readyState = 1; this.onopen?.(); }
  emit(type: string) { this.handlers.get(type)?.forEach(handler => handler()); }
}

it("follows the run on the event stream instead of polling every 15 s", async () => {
  FakeEventSource.last = undefined;
  vi.stubGlobal("EventSource", FakeEventSource);
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  let current: object = approval;
  const fetch = stub(approval, url => url.includes("progressOnly") ? Response.json(current) : undefined);
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("heading", { level: 1, name: "invoice-export-csv" })).toBeVisible();
  const stream = FakeEventSource.last as FakeEventSource | undefined;
  expect(stream?.url).toBe("/api/v1/events");
  act(() => stream?.open());
  const reads = () => fetch.mock.calls.filter(([url]) => url.includes("progressOnly")).length;
  const before = reads();
  current = { ...approval, phase: "implementing", nextAction: { ...approval.nextAction, state: "active", currentStep: "Implementing" } };
  act(() => stream?.emit("run.updated"));
  await waitFor(() => expect(reads()).toBe(before + 1));
  await waitFor(() => expect(screen.queryByRole("button", { name: "Review design" })).toBeNull());
});

it("closes a header dialog when Back or a typed address moves to another view", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub({ ...approval, run: { ...feature, status: "closed" }, phase: "draft", proposalUrl: "https://github.com/example/widgets/pull/9",
    nextAction: { state: "completed", currentStep: "Draft", waitingFor: "", advanceBy: "" } });
  renderWithToasts(<Harness />);
  await user.click(await screen.findByRole("button", { name: "Rework…" }));
  expect(screen.getByRole("dialog", { name: "Rework" })).toBeVisible();
  await act(async () => { window.location.hash = "/runs/expens-a91/findings"; });
  await waitFor(() => expect(screen.queryByRole("dialog", { name: "Rework" })).toBeNull());
  await user.click(screen.getByRole("button", { name: "Start AI Manual QA…" }));
  expect(screen.getByRole("dialog", { name: "Start AI Manual QA?" })).toBeVisible();
  await act(async () => { window.location.hash = "/runs/expens-a91"; });
  await waitFor(() => expect(screen.queryByRole("dialog", { name: "Start AI Manual QA?" })).toBeNull());
});

it("says a run that does not exist was not found, not that it is offline", async () => {
  window.history.replaceState(null, "", "/#/runs/no-such-run");
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ message: 'No run with id "no-such-run".' }, { status: 404 })));
  renderWithToasts(<Harness />);
  expect(await screen.findByRole("heading", { level: 1, name: "Run not found" })).toBeVisible();
  expect(screen.getByText("no-such-run")).toBeVisible();
  expect(screen.getByRole("link", { name: "Back to Runs" })).toHaveAttribute("href", "#/runs");
  expect(screen.queryByText(/Offline/)).toBeNull();
  expect(screen.queryByRole("button", { name: "Retry" })).toBeNull();
  expect(screen.queryByRole("tablist")).toBeNull();
});

it("names a run being read once, by its id, until its detail arrives", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  vi.stubGlobal("fetch", vi.fn(() => new Promise<Response>(() => {})));
  renderWithToasts(<Harness />);
  expect(screen.getByRole("heading", { level: 1, name: "expens-a91" })).toBeVisible();
  expect(screen.getAllByText("expens-a91")).toHaveLength(1);
  expect(screen.queryByRole("navigation", { name: "Breadcrumb" })).toBeNull();
});

// Rework reopens only a finished, published feature: a blocked run is told,
// and offered, what continues it now.
const blockedUnit = {
  ...approval, phase: "blocked", mode: "automatic",
  nextAction: { state: "blocked", currentStep: "Blocked unit theme-toggle", waitingFor: "Resolution of the blocked receipt or failed unit",
    advanceBy: "Operator: inspect the unit and gate evidence and resolve the cause; resume cannot continue this run, so abort the run and dispatch the spec again" },
};

it("advises abort for a blocked unit with nothing to resume or retry, and never offers rework", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub(blockedUnit);
  renderWithToasts(<Harness />);
  const sentence = await screen.findByText("Unit theme-toggle is blocked and waits for you.");
  const banner = sentence.closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: You: fix the cause, then abort the run and dispatch the spec again");
  expect(banner).not.toHaveTextContent(/request rework/);
  expect(screen.queryByRole("button", { name: "Rework…" })).toBeNull();
  expect(screen.getByRole("link", { name: "Inspect" })).toHaveAttribute("href", "#/runs/expens-a91/verification");
  await user.click(within(banner).getByRole("button", { name: "Abort run…" }));
  expect(screen.getByRole("dialog", { name: /Abort/ })).toBeVisible();
});

it("resumes a blocked unit and does not advise abort", async () => {
  const user = userEvent.setup();
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const resume = { resumeStep: "unit", spendsTokens: true, summary: "Resume continues only the units that stopped and keeps the design and the passed units." };
  stub({ ...blockedUnit, nextAction: { ...blockedUnit.nextAction, resume,
    advanceBy: "Operator: resolve the cause, then resume the run; resuming keeps the design and the passed units" } });
  renderWithToasts(<Harness />);
  const sentence = await screen.findByText("Unit theme-toggle is blocked and waits for you.");
  const banner = sentence.closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: You: fix the cause, then resume the run; the design and the passed units stay");
  expect(banner).not.toHaveTextContent(/abort the run/);
  await user.click(within(banner).getByRole("button", { name: "Resume…" }));
  expect(screen.getByRole("dialog", { name: /Resume this run/ })).toHaveTextContent(resume.summary);
});

it("shows an aborted blocked run as aborted: no Inspect, no advice to abort it", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  stub({ ...blockedUnit, run: { ...feature, status: "closed" }, phase: "aborted",
    nextAction: { state: "blocked", currentStep: "Run aborted", waitingFor: "Nothing; abort was recorded",
      advanceBy: "Operator can inspect retained work or start another run" } });
  renderWithToasts(<Harness />);
  const sentence = await screen.findByText("Aborted. No agent works on it any more.");
  expect(sentence.closest("[role=status]")).toHaveTextContent("Advances: Nothing; the run was aborted");
  expect(screen.getAllByText("Aborted")[0]).toHaveAttribute("data-tone", "bad");
  expect(screen.queryByText("Blocked")).toBeNull();
  expect(screen.queryByRole("link", { name: "Inspect" })).toBeNull();
  expect(screen.queryByText(/abort the run/)).toBeNull();
});

it("says a run cannot advance while its rig is suspended, and how to resume it", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const halted = { haltedBy: "rig_suspended", message: "Rig app is suspended: no agent starts on its work and its automations' runs do not advance.",
    resume: "gc --city /home/dev/cities/demo rig resume app" };
  stub({ ...approval, phase: "implementing", mode: "automatic", stages: [{ id: "implement", label: "Implement", state: "current" }],
    nextAction: { state: "waiting", currentStep: "Implement", halted,
      waitingFor: "Rig app is suspended: no agent starts on its work and its automations' runs do not advance; nothing advances the run until it resumes",
      advanceBy: "Operator: run gc --city /home/dev/cities/demo rig resume app; then Gas City continues the step" } });
  renderWithToasts(<Harness />);
  const sentence = await screen.findByText(halted.message);
  expect(sentence.closest("[role=alert]")).toHaveTextContent("Advances: You: run gc --city /home/dev/cities/demo rig resume app");
  expect(screen.getAllByText("Rig suspended")[0]).toHaveAttribute("data-tone", "bad");
  expect(screen.queryByText(/Gas City to start the next step/)).toBeNull();
});

it("advises the pending gate for a blocked run whose workflow still has one", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const gate = { id: "it-2", step: "test", unit: "search", attempt: 2, status: "closed", controlId: "it-2" };
  stub({ ...blockedUnit, gates: [gate], nextAction: { ...blockedUnit.nextAction, pendingGate: gate,
    advanceBy: "Operator: inspect the unit and gate evidence, then retry or skip the pending test gate for unit search" } });
  renderWithToasts(<Harness />);
  const sentence = await screen.findByText("Unit theme-toggle is blocked and waits for you.");
  const banner = sentence.closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: You: inspect the evidence, then retry or skip the test gate for unit search");
  expect(within(banner).getByRole("link", { name: "Resolve gate" })).toHaveAttribute("href", "#/runs/expens-a91/verification");
  expect(within(banner).queryByRole("button", { name: "Abort run…" })).toBeNull();
  expect(screen.queryByRole("button", { name: "Rework…" })).toBeNull();
});

it("offers resume for a blocked run the resume verb can continue", async () => {
  window.history.replaceState(null, "", "/#/runs/expens-a91");
  const resume = { resumeStep: "publish", spendsTokens: false, summary: "Resume runs the publication gate again on the verified run branch. No agent works." };
  stub({ ...blockedUnit, nextAction: { ...blockedUnit.nextAction, resume,
    advanceBy: "Operator: read the gate error and fix its cause, then resume the run; resuming publishes the verified work with no agent" } });
  renderWithToasts(<Harness />);
  const sentence = await screen.findByText("Unit theme-toggle is blocked and waits for you.");
  const banner = sentence.closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveTextContent("Advances: You: fix the cause, then resume the run to publish the verified work");
  expect(within(banner).getByRole("button", { name: "Resume…" })).toBeVisible();
  expect(screen.queryByRole("button", { name: "Rework…" })).toBeNull();
});

it("shows a failed review as over, with its reason, while its bead is still open", async () => {
  window.history.replaceState(null, "", "/#/runs/demo-rv7");
  const nextAction = { state: "blocked", currentStep: "Code Review Fail", waitingFor: "Nothing; the review failed. Triage is blocked: no confirmed profile",
    advanceBy: "Operator: fix the cause, then request the review again", lastTransition: "Recorded state: Fail", lastTransitionAt: "2026-12-16T13:25:00Z" };
  stub({ run: { id: "demo-rv7", kind: "review", title: "Code Review example/widgets #7", status: "in_progress", owned: false, progress: { closed: 0, total: 0 }, nextAction },
    units: [], nextAction, review: { orderName: "review-widgets", forge: "github", repository: "example/widgets", changeNumber: 7, headSha: "abc", lanes: [], findings: [],
      changeUrl: "https://github.com/example/widgets/pull/7", failureReason: "Triage is blocked: no confirmed profile" } });
  renderWithToasts(<Harness />);
  expect(await screen.findByText("The review failed. Triage is blocked: no confirmed profile")).toBeVisible();
  expect(screen.getAllByText("Failed")[0]).toHaveAttribute("data-tone", "bad");
  expect(screen.getByRole("link", { name: /Open change/ })).toHaveAttribute("href", "https://github.com/example/widgets/pull/7");
  await userEvent.setup().click(screen.getByRole("button", { name: /More|Actions/i }));
  expect(screen.queryByRole("menuitem", { name: /Abort run/ })).toBeNull();
});
