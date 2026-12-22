import { act, fireEvent, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "../App";
import { NewRun } from "./NewRun";

const publishedHead = "0123456789abcdef0123456789abcdef01234567";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

const confirmedProfile = { state: "confirmed", source: "installed", profile: "", profile_sha256: "a", confirmed: { profile: "", profile_sha256: "a" } };

/** Stubs fetch with `handler`, answering the project profile (read for a feature) as confirmed unless `profile` is given. */
function stubFetch(handler: (url: string, init?: RequestInit) => Promise<Response> | Response, profile: object = confirmedProfile) {
  vi.stubGlobal("fetch", vi.fn(async (url: string, init?: RequestInit) => url === "/api/v1/profile" ? Response.json(profile) : handler(url, init)));
}

async function chooseType(name: string) {
  await userEvent.click(screen.getByRole("button", { name: new RegExp(`^${name}`) }));
  await userEvent.click(screen.getByRole("button", { name: "Continue" }));
}

it("dispatches a Feature only after confirmation and preserves its settings on Back", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    expect(url).toBe("/api/v1/runs");
    expect(init?.method).toBe("POST");
    return Response.json({ run_id: "feature-new", phase: "planning" }, { status: 201 });
  });
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={started} />);

  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/records");
  await user.click(screen.getByRole("radio", { name: "Automatic" }));
  expect(request).not.toHaveBeenCalled();
  await user.click(screen.getByRole("button", { name: "Review run" }));
  expect(screen.getByText("Nothing has been dispatched yet.", { exact: false })).toBeVisible();
  expect(request).not.toHaveBeenCalled();

  await user.click(screen.getByRole("button", { name: "Back" }));
  expect(screen.getByRole("textbox", { name: /Specification/ })).toHaveValue("specs/records");
  expect(screen.getByRole("radio", { name: "Automatic" })).toBeChecked();
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start feature" }));

  expect(request).toHaveBeenCalledTimes(1);
  expect(request.mock.calls[0]?.[0]).toBe("/api/v1/runs");
  expect(JSON.parse(String(request.mock.calls[0]?.[1]?.body))).toEqual({ spec: "specs/records", mode: "automatic", flow: "full", questions: "ask" });
  expect(started).toHaveBeenCalledWith("feature-new");
});

it("cannot be dismissed during dispatch and focuses a submission failure", async () => {
  const user = userEvent.setup();
  const closed = vi.fn();
  const started = vi.fn();
  let finish!: (response: Response) => void;
  const pending = new Promise<Response>(resolve => { finish = resolve; });
  stubFetch(vi.fn(() => pending));
  render(<NewRun onClose={closed} onStarted={started} />);
  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/records");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start feature" }));

  const dialog = screen.getByRole("dialog");
  expect(screen.getByRole("button", { name: "Close" })).toBeDisabled();
  fireEvent(dialog, new Event("cancel", { cancelable: true }));
  fireEvent.click(dialog);
  expect(closed).not.toHaveBeenCalled();
  expect(started).not.toHaveBeenCalled();

  await act(async () => { finish(Response.json({ message: "Dispatch failed safely." }, { status: 500 })); await pending; });
  expect(await screen.findByRole("alert")).toHaveTextContent("Dispatch failed safely.");
  expect(screen.getByRole("alert")).toHaveFocus();
  expect(screen.getByRole("button", { name: "Close" })).toBeEnabled();
  expect(closed).not.toHaveBeenCalled();
});

it("leads to the project profile when a feature cannot start without a confirmed one", async () => {
  const user = userEvent.setup();
  const closed = vi.fn();
  stubFetch(vi.fn(async () => Response.json({ error: "gc_unavailable", message: "Gas City did not complete the request.",
    detail: "gc bulletfarm dispatch: exit status 1: dispatch: rig profile is unconfirmed" }, { status: 502 })));
  render(<NewRun onClose={closed} onStarted={() => undefined} />);
  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/records");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start feature" }));
  const review = await screen.findByRole("link", { name: "Review project profile" });
  expect(review).toHaveAttribute("href", "#/settings/project");
  await user.click(review);
  expect(closed).toHaveBeenCalled();
});

it("shows a refused dispatch as one sentence with the verb's output behind Technical details", async () => {
  const user = userEvent.setup();
  stubFetch(vi.fn(async () => Response.json({ error: "dispatch_rejected",
    message: "Could not start the feature: preflight failed: profile: rig profile is unconfirmed.",
    detail: "gc bulletfarm dispatch: exit status 1\ndispatch: preflight failed: profile: rig profile is unconfirmed" }, { status: 400 })));
  render(<NewRun onClose={() => undefined} onStarted={() => undefined} />);
  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/records");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start feature" }));
  const alert = await screen.findByRole("alert");
  // The panel says where to act; the pack's own words, which name its CLI, stay behind Technical details.
  expect(alert).toHaveTextContent("Review, verify and approve it in Settings › Project.");
  expect(alert).not.toHaveTextContent("bulletfarm profile");
  expect(within(alert).getByText(/exit status 1/)).not.toBeVisible();
  await user.click(within(alert).getByText("Technical details"));
  expect(within(alert).getByText(/exit status 1/)).toBeVisible();
  expect(screen.getByText("Nothing has been dispatched yet.", { exact: false })).toBeVisible();
});

it("names a run that dispatch recorded but could not start, and resumes it", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const request = vi.fn(async (url: string) => {
    if (url === "/api/v1/runs") {
      return Response.json({ error: "dispatch_rejected", runId: "demo-hwe",
        message: "Run demo-hwe was recorded but did not start: store unavailable.",
        detail: "gc bulletfarm dispatch: exit status 1\ndispatch: store unavailable" }, { status: 400 });
    }
    return Response.json({ run_id: "demo-hwe", phase: "planning" });
  });
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={started} />);
  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/records");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start feature" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("Run demo-hwe was recorded but did not start: store unavailable.");
  expect(screen.queryByText("Nothing has been dispatched yet.", { exact: false })).toBeNull();
  expect(screen.getByText(/Run demo-hwe was recorded with these settings but did not start/)).toBeVisible();
  expect(screen.queryByRole("button", { name: "Start feature" })).toBeNull();
  expect(screen.getByRole("button", { name: "Abort run" })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Resume run" }));
  expect(request).toHaveBeenLastCalledWith("/api/v1/runs/demo-hwe/resume", expect.objectContaining({ method: "POST" }));
  expect(started).toHaveBeenCalledWith("demo-hwe");
});

it("aborts a run that dispatch left behind and says nothing else was dispatched", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async (url: string) => url === "/api/v1/runs"
    ? Response.json({ error: "dispatch_rejected", runId: "demo-hwe", message: "Run demo-hwe was recorded but did not start: store unavailable." }, { status: 400 })
    : Response.json({ runId: "demo-hwe", track: "pipeline", retainedWorktrees: [], stoppedSessions: [] }));
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={() => undefined} />);
  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/records");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start feature" }));
  await user.click(await screen.findByRole("button", { name: "Abort run" }));
  expect(request).toHaveBeenLastCalledWith("/api/v1/runs/demo-hwe/abort", expect.objectContaining({ method: "POST" }));
  expect(await screen.findByText("Run demo-hwe was aborted. Nothing else was dispatched.")).toBeVisible();
  expect(screen.getByRole("button", { name: "Start feature" })).toBeVisible();
});

it("uses the saved approval preference while keeping a per-dispatch choice", async () => {
  const user = userEvent.setup();
  window.localStorage.setItem("bulletfarm.run-mode", "automatic");
  render(<NewRun onClose={() => undefined} onStarted={() => undefined} />);
  await chooseType("Feature");
  expect(screen.getByRole("radio", { name: "Automatic" })).toBeChecked();
  await user.click(screen.getByRole("radio", { name: "Manual" }));
  expect(screen.getByRole("radio", { name: "Manual" })).toBeChecked();
});

it("offers only closed published features, shows the exact revision, and starts QA", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const request = vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method === "POST") return Response.json({ qaRunId: "qa-new", sourceRunId: "feature-ready", headSha: publishedHead, state: "preparing" });
    return Response.json({ runs: [
      { id: "feature-open", title: "Open", status: "open", publishedHead: "a".repeat(40) },
      { id: "feature-unpublished", title: "Unpublished", status: "closed" },
      { id: "feature-ready", title: "Published export", status: "closed", publishedHead },
    ] });
  });
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={started} />);

  await chooseType("AI Manual QA");
  const select = await screen.findByRole("combobox", { name: /Completed feature/ });
  expect(request.mock.calls[0]?.[0]).toBe("/api/v1/runs?featuresOnly=true&includeCompleted=true");
  expect(within(select).getAllByRole("option").map(option => option.textContent)).toEqual(["Choose a feature", "Published export (feature-ready)"]);
  await user.selectOptions(select, "feature-ready");
  expect(screen.getByText(publishedHead)).toBeVisible();
  expect(request.mock.calls.filter(([, init]) => init?.method === "POST")).toHaveLength(0);

  await user.click(screen.getByRole("button", { name: "Review run" }));
  expect(screen.getAllByText(publishedHead)).toHaveLength(1);
  await user.click(screen.getByRole("button", { name: "Back" }));
  expect(screen.getByRole("combobox", { name: /Completed feature/ })).toHaveValue("feature-ready");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start QA" }));

  const post = request.mock.calls.find(([, init]) => init?.method === "POST");
  expect(post?.[0]).toBe("/api/v1/runs/feature-ready/qa");
  expect(post?.[1]).toEqual({ method: "POST" });
  expect(started).toHaveBeenCalledWith("qa-new");
});

it("names a QA run that was recorded but did not start, retries it and can abort it", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  let attempts = 0;
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/runs/feature-ready/qa" && init?.method === "POST") {
      attempts += 1;
      return attempts === 1
        ? Response.json({ error: "qa_unavailable", runId: "demo-qa1",
          message: "Run demo-qa1 was recorded but did not start: QA preview could not start." }, { status: 409 })
        : Response.json({ qaRunId: "demo-qa1", sourceRunId: "feature-ready", headSha: publishedHead, state: "running" });
    }
    return Response.json({ runs: [{ id: "feature-ready", title: "Published export", status: "closed", publishedHead }] });
  });
  vi.stubGlobal("fetch", request);
  render(<NewRun onClose={() => undefined} onStarted={started} />);
  await chooseType("AI Manual QA");
  await user.selectOptions(await screen.findByRole("combobox", { name: /Completed feature/ }), "feature-ready");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start QA" }));
  expect(await screen.findByRole("alert")).toHaveTextContent("Run demo-qa1 was recorded but did not start: QA preview could not start.");
  expect(screen.getByText(/Manual QA run demo-qa1 was recorded but did not start/)).toBeVisible();
  expect(screen.getByRole("button", { name: "Abort run" })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Retry QA" }));
  expect(started).toHaveBeenCalledWith("demo-qa1");
  expect(attempts).toBe(2);
});

it("dispatches one-off Code Review through an existing order without creating an automation", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const request = vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method === "POST") return Response.json({ order: "review-widgets", status: "started", changes: [{ number: 7, title: "Add export", url: "https://example.invalid/pull/7", headSha: "abc", beadId: "review-new" }] });
    return Response.json({ orders: [{ name: "review-widgets", repository: "example/widgets", forge: "github", enabled: false }] });
  });
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={started} />);

  await chooseType("Code Review");
  await user.selectOptions(await screen.findByRole("combobox", { name: /Automation/ }), "review-widgets");
  await user.type(screen.getByRole("textbox", { name: /Pull or merge request/ }), "https://github.com/example/widgets/pull/7");
  expect(request.mock.calls.filter(([, init]) => init?.method === "POST")).toHaveLength(0);
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Back" }));
  expect(screen.getByRole("combobox", { name: /Automation/ })).toHaveValue("review-widgets");
  expect(screen.getByRole("textbox", { name: /Pull or merge request/ })).toHaveValue("https://github.com/example/widgets/pull/7");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start review" }));

  const posts = request.mock.calls.filter(([, init]) => init?.method === "POST");
  expect(posts).toHaveLength(1);
  expect(posts[0]?.[0]).toBe("/api/v1/reviews/dispatch");
  expect(JSON.parse(String(posts[0]?.[1]?.body))).toEqual({ order: "review-widgets", change: "https://github.com/example/widgets/pull/7", dryRun: false });
  expect(started).toHaveBeenCalledWith("review-new");
});

it("leads the operator to the first Code Review automation when none exists", async () => {
  const closed = vi.fn();
  stubFetch(vi.fn(async () => Response.json({ orders: [] })));
  render(<NewRun onClose={closed} onStarted={() => undefined} />);
  await chooseType("Code Review");
  await userEvent.click(await screen.findByRole("button", { name: "New Code Review automation" }));
  expect(closed).toHaveBeenCalledTimes(1);
  expect(window.location.hash).toBe("#/automations/new/code-review");
});

it("keeps a skipped review in the dialog and explains why no run started", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  stubFetch(vi.fn(async (_url: string, init?: RequestInit) => init?.method === "POST"
    ? Response.json({ order: "review-widgets", status: "skipped", reason: "This revision was already reviewed.", changes: [] })
    : Response.json({ orders: [{ name: "review-widgets", repository: "example/widgets", forge: "github", enabled: true }] })));
  render(<NewRun onClose={() => undefined} onStarted={started} />);

  await chooseType("Code Review");
  await user.selectOptions(await screen.findByRole("combobox", { name: /Automation/ }), "review-widgets");
  await user.type(screen.getByRole("textbox", { name: /Pull or merge request/ }), "7");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start review" }));

  expect(await screen.findByText("This revision was already reviewed.")).toBeVisible();
  expect(screen.getByRole("dialog")).toBeVisible();
  expect(screen.getByRole("textbox", { name: /Pull or merge request/ })).toHaveValue("7");
  expect(started).not.toHaveBeenCalled();
});

it("opens the review run, not gc's workflow root", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  stubFetch(vi.fn(async (_url: string, init?: RequestInit) => init?.method === "POST"
    ? Response.json({ order: "review-widgets", status: "started", changes: [{ number: 7, title: "Add export", url: "https://example.invalid/pull/7", headSha: "abc", runId: "review-run", workflowId: "review-root", beadId: "review-run" }] })
    : Response.json({ orders: [{ name: "review-widgets", repository: "example/widgets", forge: "github", enabled: true }] })));
  render(<NewRun onClose={() => undefined} onStarted={started} />);
  await chooseType("Code Review");
  await user.type(await screen.findByRole("textbox", { name: /Pull or merge request/ }), "https://github.com/example/widgets/pull/7");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start review" }));
  expect(started).toHaveBeenCalledWith("review-run");
});

it("names a finished review of the same change and starts another only after confirmation", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const closed = vi.fn();
  const request = vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method !== "POST") return Response.json({ orders: [{ name: "review-widgets", repository: "example/widgets", forge: "github", enabled: true }] });
    return JSON.parse(String(init.body)).force
      ? Response.json({ order: "review-widgets", status: "started", changes: [{ number: 7, title: "Add export", url: "https://example.invalid/pull/7", headSha: "abc", runId: "review-again" }] })
      : Response.json({ order: "review-widgets", status: "skipped", changes: [],
        reason: "Change #7 at head abc was already reviewed: run review-done finished. Use force for another review of the same head.",
        existing: { runId: "review-done", active: false, headSha: "abc", sameHead: true, outcome: "pass" } });
  });
  stubFetch(request);
  render(<NewRun onClose={closed} onStarted={started} />);
  await chooseType("Code Review");
  await user.selectOptions(await screen.findByRole("combobox", { name: /Automation/ }), "review-widgets");
  await user.type(screen.getByRole("textbox", { name: /Pull or merge request/ }), "7");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start review" }));

  const banner = await screen.findByRole("status");
  expect(banner).toHaveTextContent("run review-done finished");
  expect(within(banner).getByRole("link", { name: "Open run review-done" })).toHaveAttribute("href", "#/runs/review-done");
  expect(screen.queryByRole("button", { name: "Start review" })).toBeNull();
  await user.click(screen.getByRole("button", { name: "Review again…" }));
  expect(screen.getByText(/Run review-done already reviewed this revision\. Another review runs every reviewer again/)).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Start another review" }));

  const posts = request.mock.calls.filter(([, init]) => init?.method === "POST").map(([, init]) => JSON.parse(String(init?.body)));
  expect(posts).toEqual([
    { order: "review-widgets", change: "7", dryRun: false },
    { order: "review-widgets", change: "7", dryRun: false, force: true },
  ]);
  expect(started).toHaveBeenCalledWith("review-again");
});

it("offers a full review when an earlier revision of the change was reviewed", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const request = vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method !== "POST") return Response.json({ orders: [{ name: "review-widgets", repository: "example/widgets", forge: "github", enabled: true }] });
    return JSON.parse(String(init.body)).force
      ? Response.json({ order: "review-widgets", status: "started", changes: [{ number: 7, title: "Add export", url: "https://example.invalid/pull/7", headSha: "def", runId: "review-again" }] })
      : Response.json({ order: "review-widgets", status: "skipped", changes: [], reason: "Change #7 was already reviewed at an earlier head.",
        existing: { runId: "review-done", active: false, headSha: "abc", sameHead: false, outcome: "pass" } });
  });
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={started} />);
  await chooseType("Code Review");
  await user.type(await screen.findByRole("textbox", { name: /Pull or merge request/ }), "https://github.com/example/widgets/pull/7");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start review" }));
  await user.click(await screen.findByRole("button", { name: "Review again…" }));
  expect(screen.getByText(/reviews what changed since; it spends tokens again/)).toBeVisible();
  await user.click(screen.getByRole("checkbox", { name: "Review the whole change, not only what changed since" }));
  await user.click(screen.getByRole("button", { name: "Start another review" }));
  const posts = request.mock.calls.filter(([, init]) => init?.method === "POST").map(([, init]) => JSON.parse(String(init?.body)));
  expect(posts.at(-1)).toMatchObject({ force: true, full: true });
  expect(started).toHaveBeenCalledWith("review-again");
});

it("never offers to duplicate an active review", async () => {
  const user = userEvent.setup();
  stubFetch(vi.fn(async (_url: string, init?: RequestInit) => init?.method === "POST"
    ? Response.json({ order: "review-widgets", status: "skipped", changes: [],
      reason: "Change #7 is already being reviewed: run review-live is active at the same head.",
      existing: { runId: "review-live", active: true, headSha: "abc", sameHead: true } })
    : Response.json({ orders: [{ name: "review-widgets", repository: "example/widgets", forge: "github", enabled: true }] })));
  render(<NewRun onClose={() => undefined} onStarted={() => undefined} />);
  await chooseType("Code Review");
  await user.selectOptions(await screen.findByRole("combobox", { name: /Automation/ }), "review-widgets");
  await user.type(screen.getByRole("textbox", { name: /Pull or merge request/ }), "7");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start review" }));
  const banner = await screen.findByRole("status");
  expect(banner).toHaveTextContent("run review-live is active");
  expect(within(banner).getByRole("link", { name: "Open run review-live" })).toBeVisible();
  expect(screen.queryByRole("button", { name: "Review again…" })).toBeNull();
  expect(screen.queryByRole("button", { name: "Start review" })).toBeNull();
});

it("opens from Runs, closes on success, and navigates to the returned run", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (init?.method === "POST") return Response.json({ run_id: "feature-returned", phase: "planning" }, { status: 201 });
    if (url === "/api/v1/runs/feature-returned?progressOnly=true") return Response.json({ run: { id: "feature-returned", kind: "feature", title: "Returned", status: "open", progress: { closed: 0, total: 0 } }, units: [] });
    if (url.startsWith("/api/v1/budgets")) return Response.json([]);
    if (url.includes("orders")) return Response.json({ orders: [] });
    return Response.json({ runs: [] });
  });
  stubFetch(request);
  window.location.hash = "/runs";
  render(<App />);

  await user.click((await screen.findAllByRole("button", { name: "New run" }))[0] as HTMLElement);
  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/returned");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  await user.click(screen.getByRole("button", { name: "Start feature" }));

  expect(await screen.findByRole("heading", { level: 1, name: "Returned" })).toBeVisible();
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(window.location.hash).toBe("#/runs/feature-returned");
});

it("says before Start that the rig's project profile is not confirmed", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async () => Response.json({ run_id: "feature-new" }));
  stubFetch(request, { state: "draft", source: "draft", profile: "", profile_sha256: "a", confirmed: null });
  render(<NewRun onClose={() => undefined} onStarted={() => undefined} />);
  await chooseType("Feature");
  await user.type(screen.getByRole("textbox", { name: /Specification/ }), "specs/records");
  expect(await screen.findByText(/project profile is not confirmed, so a feature cannot start yet/)).toBeVisible();
  expect(screen.getByRole("link", { name: "Review project profile" })).toHaveAttribute("href", "#/settings/project");
  expect(screen.getByRole("button", { name: "Review run" })).toBeDisabled();
  expect(request).not.toHaveBeenCalled();
});

it("checks the change before dispatch: a number needs an automation, a pasted URL needs none", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async (url: string) => url === "/api/v1/review-orders"
    ? Response.json({ orders: [{ name: "review-widgets", host: "github.com", forge: "github", repository: "example-org/widgets", enabled: true }] })
    : Response.json({ status: "started", changes: [{ beadId: "review-new" }] }));
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={() => undefined} />);
  await chooseType("Code Review");
  const automation = await screen.findByRole("combobox", { name: /Automation/ });
  expect(automation).toHaveValue("");
  const change = screen.getByRole("textbox", { name: /Pull or merge request/ });
  await user.type(change, "abc");
  expect(change).toHaveAccessibleDescription("Enter a positive change number, such as 12, or the change's full URL.");
  expect(screen.getByRole("button", { name: "Review run" })).toBeDisabled();
  await user.clear(change);
  await user.type(change, "12");
  expect(change).toHaveAccessibleDescription("A change number needs an automation: choose one, or paste the change's full URL.");
  expect(screen.getByRole("button", { name: "Review run" })).toBeDisabled();
  await user.selectOptions(automation, "review-widgets");
  expect(screen.getByRole("button", { name: "Review run" })).toBeEnabled();
  await user.selectOptions(automation, "");
  await user.clear(change);
  await user.type(change, "https://github.com/example-org/widgets/pull/12");
  expect(automation).toHaveAccessibleDescription("review-widgets watches this repository and reviews it.");
  expect(screen.getByRole("button", { name: "Review run" })).toBeEnabled();
});

it("refuses an issue URL and an unwatched repository at the details step, in the panel's words", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async (_url: string, init?: RequestInit) => init?.method === "POST" ? Response.json({}, { status: 500 }) : Response.json({ orders: [
    { name: "review-widgets", host: "github.com", forge: "github", repository: "example-org/widgets", enabled: true },
  ] }));
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={() => undefined} />);
  await chooseType("Code Review");
  const automation = await screen.findByRole("combobox", { name: /Automation/ });
  const change = screen.getByRole("textbox", { name: /Pull or merge request/ });
  const reviewRun = () => screen.getByRole("button", { name: "Review run" });

  await user.type(change, "https://github.com/example-org/widgets/issues/7");
  expect(change).toHaveAccessibleDescription(/^This URL names an issue, not a pull or merge request\./);
  expect(reviewRun()).toBeDisabled();

  await user.clear(change);
  await user.type(change, "https://github.com/other-org/thing/pull/3");
  expect(change).toHaveAccessibleDescription(/^No Code Review automation watches other-org\/thing on github\.com\./);
  expect(reviewRun()).toBeDisabled();

  await user.clear(change);
  await user.type(change, "https://gitlab.example.org/group/app/-/merge_requests/4");
  expect(change).toHaveAccessibleDescription(/^No Code Review automation watches group\/app on gitlab\.example\.org\./);
  expect(reviewRun()).toBeDisabled();

  await user.selectOptions(automation, "review-widgets");
  expect(change).toHaveAccessibleDescription(/^review-widgets watches example-org\/widgets, not group\/app\./);
  expect(reviewRun()).toBeDisabled();

  await user.clear(change);
  await user.type(change, "https://github.com/example-org/widgets/pull/7");
  expect(reviewRun()).toBeEnabled();
  expect(document.body).not.toHaveTextContent(/\border\b/);
  expect(request.mock.calls.filter(([, init]) => init?.method === "POST")).toHaveLength(0);
});

it("reviews a pasted pull request URL without choosing an automation, as `bulletfarm review URL` does", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const request = vi.fn(async (_url: string, init?: RequestInit) => init?.method === "POST"
    ? Response.json({ order: "review-widgets", status: "started", changes: [{ number: 7, title: "Add export", url: "https://github.com/example/widgets/pull/7", headSha: "abc", beadId: "review-url" }] })
    : Response.json({ orders: [
      { name: "review-widgets", repository: "example/widgets", forge: "github", enabled: true },
      { name: "review-gadgets", repository: "example/gadgets", forge: "github", enabled: true },
    ] }));
  stubFetch(request);
  render(<NewRun onClose={() => undefined} onStarted={started} />);
  await chooseType("Code Review");
  await user.type(await screen.findByRole("textbox", { name: /Pull or merge request/ }), "https://github.com/example/widgets/pull/7");
  await user.click(screen.getByRole("button", { name: "Review run" }));
  expect(screen.getByText("review-widgets — example/widgets (watches this repository)")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Start review" }));
  const posts = request.mock.calls.filter(([, init]) => init?.method === "POST");
  expect(posts).toHaveLength(1);
  expect(JSON.parse(String(posts[0]?.[1]?.body))).toEqual({ change: "https://github.com/example/widgets/pull/7", dryRun: false });
  expect(started).toHaveBeenCalledWith("review-url");
});
