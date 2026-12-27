import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { App } from "../App";
import { parseRoute } from "../routes";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

type Order = Record<string, unknown> & { name: string };

/** A fake control center holding Code Review and QA rules, answering like the API. */
function city(review: Order[] = [], qa: Order[] = []) {
  const state = { review, qa };
  const request = vi.fn(async (url: string, init: RequestInit = {}) => {
    const sweep = /^\/api\/v1\/(review|qa)-orders\/([^/?]+)\/sweep$/.exec(url);
    if (sweep) {
      return Response.json(sweep[1] === "review"
        ? { order: sweep[2], status: "started", message: "Started 1 review.", runs: [{ number: 7, runId: "rv-7" }] }
        : { order: sweep[2], status: "started", message: "No draft became ready for review since the last check.", runs: [] });
    }
    const verify = /^\/api\/v1\/qa-orders\/([^/?]+)\/verify$/.exec(url);
    if (verify) {
      const body = JSON.parse(String(init.body));
      if (body.settings.rig === "nosuchrig") {
        return Response.json({ error: "invalid_order",
          message: "Could not verify the automation: no rig named nosuchrig is bound in this city (bound: demo)." }, { status: 400 });
      }
      return Response.json({ order: verify[1], enabled: false, forge: body.settings.forge, host: body.settings.forge + ".com",
        repository: body.settings.repository, rig: "demo", firstCheck: false,
        message: "Would start AI Manual QA for 1 of the 2 open pull requests.", changes: [
          { number: 7, title: "Add export", url: "https://example.test/example/widgets/pull/7", headSha: "a".repeat(40), draft: false,
            decision: "start", cause: "ready_after_draft", detail: "Became ready for review after this automation saw it as a draft.", sourceRunId: "demo-1" },
          { number: 8, title: "Tidy styles", url: "https://example.test/example/widgets/pull/8", headSha: "b".repeat(40), draft: true,
            decision: "skip", cause: "draft", detail: "Still a draft: QA can start once it becomes ready for review." },
        ] });
    }
    if (/^\/api\/v1\/qa-orders\/[^/?]+\/runs/.test(url)) {
      return Response.json({ runs: [
        { id: "qa-run-2", outcome: "running", startedAt: "2026-12-08T09:00:00Z", changeNumber: 12, changeUrl: "https://example.test/acme/storefront/-/merge_requests/12" },
        { id: "qa-run-1", outcome: "blocked", startedAt: "2026-12-07T09:00:00Z", finishedAt: "2026-12-07T09:30:00Z", summary: "The build did not start." },
      ] });
    }
    const match =/^\/api\/v1\/(review|qa)-orders(?:\/([^/?]+))?(\/enabled)?/.exec(url);
    if (match) {
      const kind = match[1] as "review" | "qa";
      const name = match[2] ? decodeURIComponent(match[2]) : "";
      const body = init.body ? JSON.parse(String(init.body)) : undefined;
      if (!name) return Response.json({ orders: url.includes("pausedOnly") ? state.review.filter(o => o.pauseReason && !o.enabled) : state[kind] });
      if (match[3]) state[kind] = state[kind].map(o => o.name === name ? { ...o, enabled: body.enabled, pauseReason: body.enabled ? undefined : o.pauseReason } : o);
      else if (init.method === "POST") state[kind] = [...state[kind], { ...body, name, enabled: false }];
      else if (init.method === "PUT") state[kind] = state[kind].map(o => o.name === name ? { ...o, ...body } : o);
      else if (init.method === "DELETE") state[kind] = state[kind].filter(o => o.name !== name);
      return new Response(null, { status: 204 });
    }
    if (url === "/api/v1/reviews/dispatch") {
      const body = JSON.parse(String(init.body));
      if (body.change === "8" && !body.force && !body.dryRun) return Response.json({ order: body.order, status: "skipped", changes: [],
        reason: "Change #8 was already reviewed at an earlier head (head 0123): run review-done.",
        existing: { runId: "review-done", active: false, headSha: "0123", sameHead: false, outcome: "pass" } });
      return Response.json({ order: body.order, status: body.dryRun ? "preview" : "started",
        changes: [{ number: 7, title: "Add export", url: "https://example.test/acme/widgets/pull/7", ...(body.dryRun ? {} : { runId: "review-run-7", workflowId: "review-root-7", beadId: "review-run-7" }) }] });
    }
    if (url === "/api/v1/orders") return Response.json({ orders: [
      { name: "review-widgets", scopedName: "review-widgets", type: "exec", trigger: "cooldown", interval: "5m", enabled: true },
      { name: "gc-cleanup", scopedName: "maintenance.gc-cleanup", type: "formula", trigger: "cron", schedule: "0 3 * * *", enabled: true },
    ] });
    if (url.startsWith("/api/v1/review-history")) return Response.json({ reviews: [], hasMore: false });
    return Response.json([]);
  });
  vi.stubGlobal("fetch", request);
  return { state, request };
}

const widgets: Order = { name: "review-widgets", forge: "github", host: "github.com", repository: "acme/widgets", mode: "report", enabled: true, filters: { target_branches: ["main"] } };
const storefront: Order = { name: "qa-storefront", forge: "gitlab", repository: "acme/storefront", interval: "10m", enabled: false };

it("redirects old automation bookmarks through the alias table", () => {
  expect(parseRoute("#/automatizations").redirect).toBe("#/automations/rules");
  expect(parseRoute("#/automatizations/code-review").redirect).toBe("#/automations/rules?type=review");
  expect(parseRoute("#/automatizations/code-review/history").redirect).toBe("#/automations/history");
  expect(parseRoute("#/automatizations/scheduled").redirect).toBe("#/automations/schedule");
  expect(parseRoute("#/automatizations/new/qa").redirect).toBe("#/automations/new/qa");
  expect(parseRoute("#/witness").redirect).toBe("#/automations/rules?type=review");
  expect(parseRoute("#/witness/history").redirect).toBe("#/automations/history");
  expect(parseRoute("#/features/demo-1/design").redirect).toBe("#/runs/demo-1/design");
  expect(parseRoute("#/settings/network").redirect).toBe("#/settings/access");
  expect(parseRoute("#/guzzoline").redirect).toBe("#/guzzoline/spend");
  expect(parseRoute("#/automations/rules?type=qa")).toEqual({ path: "automations/rules", query: "type=qa", area: "automations" });
});

it("lists both kinds of rule in one table and filters them through the address", async () => {
  const user = userEvent.setup();
  city([widgets], [storefront]);
  window.location.hash = "/automatizations";
  render(<App />);
  const table = await screen.findByRole("table", { name: "Automation rules" });
  await waitFor(() => expect(window.location.hash).toBe("#/automations/rules"));
  expect(await within(table).findByText("acme/storefront")).toBeVisible();
  expect(within(table).getByText("github.com/acme/widgets")).toBeVisible();
  expect(within(table).getByText(/New or updated PR\/MR · target main · skip drafts · every 5m/)).toBeVisible();
  expect(within(table).getByText(/Draft → ready for review · every 10m/)).toBeVisible();
  expect(within(table).getByText(/GitHub · review-widgets · Report only/)).toBeVisible();
  expect(screen.getByText("2 rules")).toBeVisible();
  await user.selectOptions(screen.getByLabelText("Type"), "qa");
  expect(window.location.hash).toBe("#/automations/rules?type=qa");
  expect(await screen.findByText("1 of 2 rules")).toBeVisible();
  expect(within(table).queryByText("github.com/acme/widgets")).toBeNull();
  await user.click(screen.getByRole("button", { name: "Clear filters" }));
  expect(window.location.hash).toBe("#/automations/rules");
  expect(screen.queryByRole("button", { name: /^Refresh$/ })).toBeNull();
  expect(screen.getByText(/^Live/)).toBeVisible();
});

it("says enabled rules do not run while the rig is suspended, and how to resume it", async () => {
  const { request } = city([widgets], [storefront]);
  const halted = { haltedBy: "rig_suspended", message: "Rig demo is suspended: no agent starts on its work and its automations' runs do not advance.",
    resume: "gc --city /home/dev/cities/demo rig resume demo" };
  vi.stubGlobal("fetch", vi.fn(async (url: string, init?: RequestInit) => {
    const response = await request(url, init);
    return /^\/api\/v1\/(review|qa)-orders$/.test(url) ? Response.json({ ...(await response.json()), halted }) : response;
  }));
  window.location.hash = "/automations/rules";
  render(<App />);
  const table = await screen.findByRole("table", { name: "Automation rules" });
  const banner = (await screen.findByText(/Rig demo is suspended/)).closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveTextContent("Enabled automations do not run until it resumes.");
  expect(within(banner).getByText(/rig resume demo/)).toBeInTheDocument();
  const enabled = within(table).getByText("github.com/acme/widgets").closest("tr") as HTMLElement;
  const disabled = within(table).getByText("acme/storefront").closest("tr") as HTMLElement;
  expect(within(enabled).getByText("Not running")).toHaveAttribute("data-tone", "bad");
  expect(within(disabled).queryByText("Not running")).toBeNull();
});

it("confirms before enabling, disables at once, and reports both in toasts", async () => {
  const user = userEvent.setup();
  const { state, request } = city([], [storefront]);
  window.location.hash = "/automations/rules";
  render(<App />);
  const toggle = await screen.findByRole("switch", { name: "Enabled: AI Manual QA for acme/storefront" });
  await user.click(toggle);
  const dialog = await screen.findByRole("dialog");
  expect(dialog).toHaveTextContent("Every 10m it checks acme/storefront.");
  expect(dialog).toHaveTextContent("spends tokens");
  expect(request.mock.calls.some(([url]) => String(url).endsWith("/enabled"))).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Enable automation" }));
  expect(await screen.findByText("AI Manual QA for acme/storefront enabled.")).toBeVisible();
  expect(state.qa[0]?.enabled).toBe(true);
  await waitFor(() => expect(screen.getByRole("switch", { name: "Enabled: AI Manual QA for acme/storefront" })).toBeChecked());
  await user.click(screen.getByRole("switch", { name: "Enabled: AI Manual QA for acme/storefront" }));
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(await screen.findByText("AI Manual QA for acme/storefront disabled.")).toBeVisible();
  expect(state.qa[0]?.enabled).toBe(false);
});

it("creates a Code Review automation through the type picker and wizard dialogs, disabled", async () => {
  const user = userEvent.setup();
  const { state, request } = city();
  window.location.hash = "/automations/rules";
  render(<App />);
  expect(await screen.findByRole("heading", { name: "No automations" })).toBeVisible();
  await user.click(screen.getAllByRole("button", { name: "New automation" })[0] as HTMLElement);
  expect(window.location.hash).toBe("#/automations/new");
  const picker = await screen.findByRole("dialog");
  expect(within(picker).getByRole("button", { name: "Continue" })).toBeDisabled();
  expect(within(picker).getByRole("button", { name: /Code Review/ })).toHaveTextContent(/Trigger: A new or updated PR\/MR/);
  await user.click(within(picker).getByRole("button", { name: /Code Review/ }));
  await user.click(within(picker).getByRole("button", { name: "Continue" }));
  expect(window.location.hash).toBe("#/automations/new/code-review");
  const wizard = await screen.findByRole("dialog");
  expect(within(wizard).getByText("Step 1 of 5 · Repository")).toBeVisible();
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText("Enter the repository path.")).toBeVisible();
  await user.type(within(wizard).getByRole("textbox", { name: /^Name/ }), "example");
  expect(within(wizard).getByText("Saved as review-example in the city's orders/.")).toBeVisible();
  await user.type(within(wizard).getByRole("textbox", { name: /^Repository/ }), "example/widgets");
  await user.click(within(wizard).getByRole("radio", { name: "GitLab" }));
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  await user.type(within(wizard).getByLabelText("Changed path globs"), "ui/**{Enter}");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText("Step 3 of 5 · How to review")).toBeVisible();
  await user.click(within(wizard).getByText("Limits"));
  expect(within(wizard).getByRole("spinbutton", { name: /^Inline comments per review/ })).toHaveAccessibleDescription(/one line each.*Leave empty for 5\./);
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  // Verify: a free dry run of the unsaved settings, before anything is saved.
  expect(within(wizard).getByText("Step 4 of 5 · Verify")).toBeVisible();
  expect(await within(wizard).findByText("The next check would review 1 merge request:")).toBeVisible();
  expect(within(wizard).getByRole("link", { name: /#7 Add export/ })).toBeVisible();
  const preview = request.mock.calls.find(([url]) => url === "/api/v1/reviews/dispatch");
  expect(JSON.parse(String(preview?.[1]?.body))).toMatchObject({ order: "review-example", dryRun: true,
    settings: { forge: "gitlab", repository: "example/widgets", filters: { paths: ["ui/**"] } } });
  expect(state.review).toEqual([]);
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText("gitlab.com/example/widgets")).toBeVisible();
  expect(within(wizard).getByText("ui/**")).toBeVisible();
  await user.click(within(wizard).getByRole("button", { name: "Back" }));
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  await user.click(within(wizard).getByRole("button", { name: "Create automation" }));
  expect(await screen.findByText("Code Review automation review-example created, disabled.")).toBeVisible();
  await waitFor(() => expect(window.location.hash).toBe("#/automations/rules"));
  expect(await screen.findByRole("switch", { name: "Enabled: Code Review for example/widgets" })).not.toBeChecked();
  expect(state.review[0]).toMatchObject({ name: "review-example", forge: "gitlab", repository: "example/widgets", filters: { paths: ["ui/**"] } });
  expect(request.mock.calls.some(([url]) => url === "/api/v1/orders")).toBe(false);
});

it("creates and enables an AI Manual QA automation from a wizard bookmark, then edits and removes it", async () => {
  const user = userEvent.setup();
  const { state, request } = city();
  window.location.hash = "/automatizations/new/qa";
  render(<App />);
  const wizard = await screen.findByRole("dialog");
  await waitFor(() => expect(window.location.hash).toBe("#/automations/new/qa"));
  await user.type(within(wizard).getByRole("textbox", { name: /^Name/ }), "qa-example");
  // GitHub names a repository owner/name; GitLab group/project.
  const repository = within(wizard).getByRole("textbox", { name: /^Repository/ });
  expect(repository).toHaveAttribute("placeholder", "owner/name");
  await user.click(within(wizard).getByRole("radio", { name: "GitLab" }));
  expect(repository).toHaveAttribute("placeholder", "group/project");
  await user.click(within(wizard).getByRole("radio", { name: "GitHub" }));
  await user.type(repository, "example/widgets");
  await user.type(within(wizard).getByLabelText("Rig"), "demo");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  await user.type(within(wizard).getByLabelText(/Check every/), "10m");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  // Verify: a free dry run of the unsaved settings, before anything is saved.
  expect(within(wizard).getByText("Step 3 of 4 · Verify")).toBeVisible();
  expect(await within(wizard).findByText("Would start AI Manual QA for 1 of the 2 open pull requests.")).toBeVisible();
  const dryRun = within(wizard).getByRole("table", { name: "Dry run of qa-example" });
  const [, startRow, skipRow] = within(dryRun).getAllByRole("row");
  expect(within(startRow as HTMLElement).getByRole("link", { name: /#7 Add export/ })).toBeVisible();
  expect(startRow).toHaveTextContent("Starts QA");
  expect(skipRow).toHaveTextContent("Skips");
  expect(skipRow).toHaveTextContent("Still a draft");
  const verify = request.mock.calls.find(([url]) => url === "/api/v1/qa-orders/qa-example/verify");
  expect(JSON.parse(String(verify?.[1]?.body))).toEqual({ settings: { forge: "github", repository: "example/widgets", rig: "demo", interval: "10m" } });
  expect(state.qa).toEqual([]);
  await user.click(within(wizard).getByRole("button", { name: "Verify again" }));
  expect(await within(wizard).findByText("Would start AI Manual QA for 1 of the 2 open pull requests.")).toBeVisible();
  expect(request.mock.calls.filter(([url]) => url === "/api/v1/qa-orders/qa-example/verify")).toHaveLength(2);
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText(/previously observed draft pull request/)).toBeVisible();
  await user.click(within(wizard).getByRole("button", { name: "Create and enable…" }));
  const confirm = await screen.findByRole("dialog", { name: "Enable AI Manual QA?" });
  expect(window.location.hash).toBe("#/automations/rules");
  await user.click(within(confirm).getByRole("button", { name: "Enable automation" }));
  expect(await screen.findByText("AI Manual QA for example/widgets enabled.")).toBeVisible();
  expect(state.qa[0]).toMatchObject({ name: "qa-example", rig: "demo", interval: "10m", enabled: true });

  await user.click(await screen.findByRole("button", { name: "Actions for AI Manual QA for example/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Edit…" }));
  const edit = await screen.findByRole("dialog", { name: "Edit automation" });
  // The same short name the create wizard asked for, kept: editing does not rename the rule.
  const name = within(edit).getByRole("textbox", { name: /^Name/ });
  expect(name).toHaveAttribute("readonly");
  expect(name).toHaveValue("example");
  expect(within(edit).getByText(/A rule keeps its name.*Saved as qa-example/)).toBeVisible();
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  await user.clear(within(edit).getByLabelText(/Check every/));
  await user.type(within(edit).getByLabelText(/Check every/), "15m");
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  expect(await within(edit).findByText("Would start AI Manual QA for 1 of the 2 open pull requests.")).toBeVisible();
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  await user.click(within(edit).getByRole("button", { name: "Save changes" }));
  expect(await screen.findByText("AI Manual QA for example/widgets saved.")).toBeVisible();
  expect(state.qa[0]?.interval).toBe("15m");

  await user.click(screen.getByRole("button", { name: "Actions for AI Manual QA for example/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Remove automation…" }));
  const remove = await screen.findByRole("dialog", { name: "Remove automation?" });
  await user.click(within(remove).getByRole("button", { name: "Remove automation" }));
  expect(await screen.findByText("AI Manual QA for example/widgets removed.")).toBeVisible();
  expect(state.qa).toEqual([]);
});

it("names the switch to posting findings when an edit turns it on", async () => {
  const user = userEvent.setup();
  const { state } = city([widgets]);
  window.location.hash = "/automations/rules";
  render(<App />);
  await user.click(await screen.findByRole("button", { name: "Actions for Code Review for github.com/acme/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Edit…" }));
  const edit = await screen.findByRole("dialog", { name: "Edit automation" });
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  await user.click(within(edit).getByRole("radio", { name: "Post findings" }));
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  expect(within(edit).getByText("Saving starts posting findings to GitHub for github.com/acme/widgets.")).toBeVisible();
  await user.click(within(edit).getByRole("button", { name: "Save and post findings" }));
  expect(await screen.findByText("Code Review for github.com/acme/widgets saved.")).toBeVisible();
  expect(state.review[0]?.mode).toBe("post");
});

it("previews and starts a review of one change from the row menu", async () => {
  const user = userEvent.setup();
  const { request } = city([widgets]);
  window.location.hash = "/automations/rules";
  render(<App />);
  await user.click(await screen.findByRole("button", { name: "Actions for Code Review for github.com/acme/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Review a change…" }));
  const dialog = await screen.findByRole("dialog", { name: "Review a change" });
  expect(within(dialog).getByRole("button", { name: "Start review" })).toBeDisabled();
  expect(within(dialog).getAllByRole("button", { name: "Close" })).toHaveLength(1);
  // Where the findings go is said before anything starts.
  expect(dialog).toHaveTextContent("Its findings are only recorded here: nothing is posted on the change.");
  await user.click(within(dialog).getByRole("button", { name: "Preview" }));
  expect(await within(dialog).findByText("1 eligible change.")).toBeVisible();
  await user.type(within(dialog).getByRole("textbox", { name: /Change number/ }), "7");
  await user.click(within(dialog).getByRole("checkbox"));
  // Reviewing again repeats work that may exist: it is confirmed first.
  await user.click(within(dialog).getByRole("button", { name: "Review again…" }));
  const confirm = await screen.findByRole("dialog", { name: "Review 7 again?" });
  expect(request.mock.calls.filter(([url]) => url === "/api/v1/reviews/dispatch")).toHaveLength(1);
  await user.click(within(confirm).getByRole("button", { name: "Start another review" }));
  expect(await screen.findByText("Code Review started for github.com/acme/widgets 7.")).toBeVisible();
  expect(within(dialog).getByRole("link", { name: "Open run" })).toHaveAttribute("href", "#/runs/review-run-7");
  const calls = request.mock.calls.filter(([url]) => url === "/api/v1/reviews/dispatch");
  expect(JSON.parse(String(calls[1]?.[1]?.body))).toEqual({ order: "review-widgets", change: "7", dryRun: false, force: true });
});

it("names the earlier review of a change and confirms before reviewing it again", async () => {
  const user = userEvent.setup();
  const { request } = city([widgets]);
  window.location.hash = "/automations/rules";
  render(<App />);
  await user.click(await screen.findByRole("button", { name: "Actions for Code Review for github.com/acme/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Review a change…" }));
  const dialog = await screen.findByRole("dialog", { name: "Review a change" });
  await user.type(within(dialog).getByRole("textbox", { name: /Change number/ }), "8");
  await user.click(within(dialog).getByRole("button", { name: "Start review" }));
  expect(await within(dialog).findByText(/already reviewed at an earlier head/)).toBeVisible();
  expect(within(dialog).getByRole("link", { name: "Open run review-done" })).toHaveAttribute("href", "#/runs/review-done");
  await user.click(within(dialog).getByRole("button", { name: "Review again…" }));
  const confirm = await screen.findByRole("dialog", { name: "Review 8 again?" });
  expect(confirm).toHaveTextContent("Run review-done already reviewed an earlier revision of this change.");
  await user.click(within(confirm).getByRole("button", { name: "Start another review" }));
  expect(await screen.findByText("Code Review started for github.com/acme/widgets 8.")).toBeVisible();
  const bodies = request.mock.calls.filter(([url]) => url === "/api/v1/reviews/dispatch").map(([, init]) => JSON.parse(String(init?.body)));
  expect(bodies).toEqual([
    { order: "review-widgets", change: "8", dryRun: false, force: false },
    { order: "review-widgets", change: "8", dryRun: false, force: true },
  ]);
});

it("offers a full review when an earlier revision was reviewed", async () => {
  const user = userEvent.setup();
  const { request } = city([widgets]);
  window.location.hash = "/automations/rules";
  render(<App />);
  await user.click(await screen.findByRole("button", { name: "Actions for Code Review for github.com/acme/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Review a change…" }));
  const dialog = await screen.findByRole("dialog", { name: "Review a change" });
  await user.type(within(dialog).getByRole("textbox", { name: /Change number/ }), "8");
  await user.click(within(dialog).getByRole("button", { name: "Start review" }));
  await user.click(await within(dialog).findByRole("button", { name: "Review again…" }));
  const confirm = await screen.findByRole("dialog", { name: "Review 8 again?" });
  expect(confirm).toHaveTextContent("checks whether the earlier findings were fixed and reviews what changed since");
  await user.click(within(confirm).getByRole("checkbox", { name: "Review the whole change, not only what changed since" }));
  await user.click(within(confirm).getByRole("button", { name: "Start another review" }));
  expect(await screen.findByText("Code Review started for github.com/acme/widgets 8.")).toBeVisible();
  const bodies = request.mock.calls.filter(([url]) => url === "/api/v1/reviews/dispatch").map(([, init]) => JSON.parse(String(init?.body)));
  expect(bodies.at(-1)).toEqual({ order: "review-widgets", change: "8", dryRun: false, force: true, full: true });
});

it("shows a paused rule as one banner on the Rules tab and resumes it after confirmation", async () => {
  const user = userEvent.setup();
  const { state, request } = city([{ ...widgets, enabled: false, pauseReason: "3 consecutive review failures" }]);
  window.location.hash = "/automations/rules";
  render(<App />);
  const banner = await screen.findByRole("alert");
  expect(banner).toHaveTextContent("Code Review for github.com/acme/widgets is paused after 3 consecutive review failures.");
  expect(within(screen.getByRole("table", { name: "Automation rules" })).getByText("Paused")).toHaveAttribute("data-tone", "bad");
  // The global pause banner stays away from Automations: one banner, and the nav counts the paused rule.
  expect(screen.getAllByRole("alert")).toHaveLength(1);
  expect(await screen.findByRole("link", { name: "Automations 1 automation paused" })).toBeVisible();
  expect(request.mock.calls.some(([url]) => String(url).includes("pausedOnly"))).toBe(true);
  await user.click(within(banner).getByRole("button", { name: "Resume…" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Enable automation" }));
  expect(await screen.findByText("Code Review for github.com/acme/widgets enabled.")).toBeVisible();
  expect(state.review[0]?.enabled).toBe(true);
  await waitFor(() => expect(screen.queryByRole("alert")).toBeNull());
});

it("opens History and Schedule as tabs with their own addresses", async () => {
  const user = userEvent.setup();
  const { request } = city([widgets]);
  window.location.hash = "/automatizations/code-review/history";
  render(<App />);
  expect(await screen.findByRole("tab", { name: "History", selected: true })).toBeVisible();
  await waitFor(() => expect(window.location.hash).toBe("#/automations/history"));
  expect(await screen.findByText("No completed reviews.")).toBeVisible();
  expect(document.title).toBe("History · Automations · Bullet Farm");
  await user.click(screen.getByRole("tab", { name: "Schedule" }));
  expect(window.location.hash).toBe("#/automations/schedule");
  const table = await screen.findByRole("table", { name: "Scheduled gc orders" });
  expect(await within(table).findByText("review-widgets")).toBeVisible();
  expect(within(table).getByRole("link", { name: "Automation" })).toHaveAttribute("href", "#/automations/rules/review-widgets");
  expect(within(table).queryByText("maintenance.gc-cleanup")).toBeNull();
  await user.click(screen.getByRole("radio", { name: "All" }));
  expect(await within(table).findByText("maintenance.gc-cleanup")).toBeVisible();
  expect(within(table).getByText("City")).toBeVisible();
  expect(request.mock.calls.filter(([url]) => url === "/api/v1/orders").length).toBeGreaterThan(0);
});

it("shows a short error with technical details when the rules cannot be read", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(
    { error: "gc_unavailable", message: "Gas City could not be read.", detail: "gc bulletfarm order list: exit status 1\nstore unavailable" }, { status: 502 })));
  window.location.hash = "/automations/rules";
  render(<App />);
  const alert = await screen.findByRole("alert");
  expect(alert).toHaveTextContent("Gas City could not be read.");
  expect(alert).not.toHaveTextContent(/^.*store unavailable.*Technical details/);
  await userEvent.click(within(alert).getByText("Technical details"));
  expect(within(alert).getByText(/store unavailable/)).toBeVisible();
  expect(screen.getByText(/^Offline/)).toBeVisible();
});

it("marks a rule's page Offline beside the problem when the rule cannot be read", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ error: "gc_unavailable", message: "Gas City could not be read." }, { status: 502 })));
  window.location.hash = "/automations/rules/review-widgets";
  render(<App />);
  expect(await screen.findByText("Gas City could not be read.")).toBeVisible();
  expect(screen.getByText(/^Offline/)).toBeVisible();
});

it("shows each rule's last activity and runs a sweep now after a confirmation that says it spends tokens", async () => {
  const user = userEvent.setup();
  const { request } = city(
    [{ ...widgets, lastActivityAt: "2026-12-08T10:00:00Z", lastOutcome: "failed", lastRunId: "rv-1" }],
    [{ ...storefront, enabled: true }],
  );
  window.location.hash = "/automations/rules";
  render(<App />);
  const table = await screen.findByRole("table", { name: "Automation rules" });
  expect(within(table).getByRole("columnheader", { name: /Last activity/ })).toBeVisible();
  expect(await within(table).findByText("Failed")).toHaveAttribute("data-tone", "bad");
  expect(within(table).getByText("No run started")).toBeVisible();
  expect(within(table).getByRole("link", { name: "github.com/acme/widgets" })).toHaveAttribute("href", "#/automations/rules/review-widgets");
  await user.click(screen.getByRole("button", { name: "Actions for Code Review for github.com/acme/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Run now…" }));
  const confirm = await screen.findByRole("dialog", { name: "Run now?" });
  expect(confirm).toHaveTextContent("It starts up to 5 reviews of eligible changes; each spends tokens and records findings without posting them.");
  expect(request.mock.calls.some(([url]) => String(url).endsWith("/sweep"))).toBe(false);
  await user.click(within(confirm).getByRole("button", { name: "Run now and spend tokens" }));
  expect(await screen.findByText("Code Review for github.com/acme/widgets: Started 1 review.")).toBeVisible();
  expect(request).toHaveBeenCalledWith("/api/v1/review-orders/review-widgets/sweep", expect.objectContaining({ method: "POST" }));
});

it("says when each rule last checked and what came of it, also when it started nothing", async () => {
  const check = (patch: Record<string, unknown>) => ({ startedAt: "2026-12-08T10:00:00Z", finishedAt: "2026-12-08T10:00:04Z",
    trigger: "interval", result: "nothing", message: "No eligible changes to review.", startedRuns: 0, ...patch });
  const reason = `bash forge.sh exited 4: not authorized. ${"x".repeat(200)} end`;
  city([
    { ...widgets, lastCheck: check({}) },
    { ...widgets, name: "review-broken", repository: "acme/broken", lastCheck: check({ result: "failed", message: reason }) },
    { ...widgets, name: "review-busy", repository: "acme/busy", lastCheck: check({ result: "running", finishedAt: undefined }) },
    { ...widgets, name: "review-new", repository: "acme/new" },
  ], [{ ...storefront, enabled: true, lastCheck: check({ result: "started", startedRuns: 2 }) }]);
  window.location.hash = "/automations/rules";
  render(<App />);
  const table = await screen.findByRole("table", { name: "Automation rules" });
  const row = async (name: string) => (await within(table).findByRole("link", { name })).closest("tr");
  expect(await row("github.com/acme/widgets")).toHaveTextContent(/No run started\s*Checked .+: nothing to start/);
  expect(await row("github.com/acme/broken")).toHaveTextContent(/Check failed .+: bash forge\.sh exited 4: not authorized\. x+…/);
  expect(await row("github.com/acme/busy")).toHaveTextContent(/Checking since /);
  expect(await row("github.com/acme/new")).toHaveTextContent("No check recorded");
  expect(await row("acme/storefront")).toHaveTextContent(/Checked .+: started 2 runs/);
});

it("shows a rule's last check in full on its page, and reads it again after a failed Run now", async () => {
  const user = userEvent.setup();
  const { state, request } = city([{ ...widgets, lastCheck: { startedAt: "2026-12-08T10:00:00Z", finishedAt: "2026-12-08T10:00:04Z",
    trigger: "interval", result: "nothing", message: "No eligible changes to review.", startedRuns: 0 } }]);
  window.location.hash = "/automations/rules/review-widgets";
  render(<App />);
  expect(await screen.findByText("Nothing to start")).toHaveAttribute("data-tone", "idle");
  expect(screen.getByText("On its interval")).toBeVisible();
  expect(screen.getByText("No eligible changes to review.")).toBeVisible();

  const answer = request.getMockImplementation() ?? fetch;
  request.mockImplementation(async (url: string, init: RequestInit = {}) => {
    if (!url.endsWith("/sweep")) return answer(url, init);
    state.review = state.review.map(order => ({ ...order, lastCheck: { startedAt: "2026-12-08T11:00:00Z", finishedAt: "2026-12-08T11:00:01Z",
      trigger: "run_now", result: "failed", message: "could not resolve host", startedRuns: 0 } }));
    return Response.json({ error: "gc_failed", message: "Gas City could not run the check." }, { status: 502 });
  });
  await user.click(screen.getByRole("button", { name: "Run now…" }));
  const confirm = await screen.findByRole("dialog", { name: "Run now?" });
  await user.click(within(confirm).getByRole("button", { name: "Run now and spend tokens" }));
  expect(await within(confirm).findByText("Gas City could not run the check.")).toBeVisible();
  await user.click(within(confirm).getByRole("button", { name: "Cancel" }));
  expect(await screen.findByText("Check failed")).toHaveAttribute("data-tone", "bad");
  expect(screen.getByText("could not resolve host")).toBeVisible();
});

it("does not offer Run now for a disabled rule", async () => {
  const user = userEvent.setup();
  city([], [storefront]);
  window.location.hash = "/automations/rules";
  render(<App />);
  await user.click(await screen.findByRole("button", { name: "Actions for AI Manual QA for acme/storefront" }));
  expect(screen.getByRole("menuitem", { name: "Run now… (enable it first)" })).toBeDisabled();
});

it("opens a Code Review rule's page with its reviews, settings and header actions", async () => {
  const user = userEvent.setup();
  const { state, request } = city([{ ...widgets, lastActivityAt: "2026-12-08T10:00:00Z", lastOutcome: "passed", lastRunId: "rv-1" }]);
  window.location.hash = "/automations/rules/review-widgets";
  render(<App />);
  expect(await screen.findByRole("heading", { name: "review-widgets" })).toBeVisible();
  expect(document.title).toBe("Automation · Automations · Bullet Farm");
  expect(screen.getByRole("link", { name: "Back to Automations" })).toHaveAttribute("href", "#/automations/rules");
  expect(screen.getByText("Enabled")).toHaveAttribute("data-tone", "ok");
  expect(screen.getByRole("tab", { name: "Activity", selected: true })).toBeVisible();
  expect(await screen.findByText("This automation has not completed a review yet.")).toBeVisible();
  expect(screen.getByRole("link", { name: "rv-1" })).toHaveAttribute("href", "#/runs/rv-1");
  expect(request.mock.calls.some(([url]) => url === "/api/v1/review-history?limit=50&offset=0&order=review-widgets")).toBe(true);

  await user.click(screen.getByRole("tab", { name: "Settings" }));
  expect(window.location.hash).toBe("#/automations/rules/review-widgets/settings");
  expect(await screen.findByText("Report only")).toBeVisible();
  expect(screen.getByText("target main · skip drafts")).toBeVisible();

  await user.click(screen.getByRole("button", { name: "Run now…" }));
  await user.click(within(await screen.findByRole("dialog", { name: "Run now?" })).getByRole("button", { name: "Run now and spend tokens" }));
  expect(await screen.findByText("Code Review for github.com/acme/widgets: Started 1 review.")).toBeVisible();

  await user.click(screen.getByRole("link", { name: "Edit" }));
  expect(window.location.hash).toBe("#/automations/rules/review-widgets/edit");
  const edit = await screen.findByRole("dialog", { name: "Edit automation" });
  await user.click(within(edit).getByRole("button", { name: "Cancel" }));
  await waitFor(() => expect(window.location.hash).toBe("#/automations/rules/review-widgets"));

  await user.click(screen.getByRole("button", { name: "Disable" }));
  expect(await screen.findByText("Code Review for github.com/acme/widgets disabled.")).toBeVisible();
  expect(state.review[0]?.enabled).toBe(false);
  await waitFor(() => expect(screen.getByRole("button", { name: "Run now…" })).toBeDisabled());
  await user.click(screen.getByRole("button", { name: "Enable…" }));
  await user.click(within(await screen.findByRole("dialog", { name: "Enable Code Review?" })).getByRole("button", { name: "Enable automation" }));
  expect(await screen.findByText("Code Review for github.com/acme/widgets enabled.")).toBeVisible();

  await user.click(screen.getByRole("button", { name: "More actions for Code Review for github.com/acme/widgets" }));
  await user.click(screen.getByRole("menuitem", { name: "Remove automation…" }));
  await user.click(within(await screen.findByRole("dialog", { name: "Remove automation?" })).getByRole("button", { name: "Remove automation" }));
  await waitFor(() => expect(window.location.hash).toBe("#/automations/rules"));
  expect(state.review).toEqual([]);
});

it("opens an AI Manual QA rule's page with the runs it started", async () => {
  city([], [{ ...storefront, enabled: true }]);
  window.location.hash = "/automations/rules/qa-storefront";
  render(<App />);
  const table = await screen.findByRole("table", { name: "Runs started by qa-storefront" });
  expect(await within(table).findByRole("link", { name: "qa-run-2" })).toHaveAttribute("href", "#/runs/qa-run-2");
  expect(within(table).getByText("Running")).toHaveAttribute("data-tone", "wait");
  expect(within(table).getByText("Blocked")).toHaveAttribute("data-tone", "bad");
  expect(within(table).getByText("The build did not start.")).toBeVisible();
  expect(screen.queryByRole("menuitem", { name: "Review a change…" })).toBeNull();
});

it("says when a rule does not exist", async () => {
  city([widgets]);
  window.location.hash = "/automations/rules/review-gone";
  render(<App />);
  expect(await screen.findByRole("heading", { name: "Automation not found" })).toBeVisible();
});

it("filters History by rule on the server, through the address", async () => {
  const user = userEvent.setup();
  const { request } = city([widgets, { ...widgets, name: "review-other", repository: "acme/other" }]);
  window.location.hash = "/automations/history";
  render(<App />);
  const rule = await screen.findByRole("combobox", { name: "Rule" });
  await waitFor(() => expect(within(rule).getAllByRole("option")).toHaveLength(3));
  await user.selectOptions(rule, "review-other");
  expect(window.location.hash).toBe("#/automations/history?rule=review-other");
  await waitFor(() => expect(request.mock.calls.some(([url]) => url === "/api/v1/review-history?limit=50&offset=0&order=review-other")).toBe(true));
  expect(await screen.findByText("No reviews by this rule.")).toBeVisible();
});

it("refuses an invalid repository at the first step and a setting Verify refused, as saving would", async () => {
  const user = userEvent.setup();
  const { state, request } = city();
  window.location.hash = "/automations/new/qa";
  render(<App />);
  const wizard = await screen.findByRole("dialog");
  await user.type(within(wizard).getByRole("textbox", { name: /^Name/ }), "x2");
  const repository = within(wizard).getByRole("textbox", { name: /^Repository/ });
  await user.type(repository, "not a repo");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText("Step 1 of 4 · Repository")).toBeVisible();
  expect(within(wizard).getByText(/Use owner\/name: letters, digits/)).toBeVisible();
  await user.clear(repository);
  await user.type(repository, "example/widgets/extra");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText("On GitHub a repository is owner/name.")).toBeVisible();
  await user.clear(repository);
  await user.type(repository, "example/widgets");
  await user.type(within(wizard).getByLabelText("Rig"), "nosuchrig");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  // The dry run refused the settings: saving would be refused too, so Verify does not offer to continue.
  expect(await within(wizard).findByText(/no rig named nosuchrig is bound in this city.*Saving would be refused too/)).toBeVisible();
  expect(within(wizard).queryByText(/You can still save/)).toBeNull();
  expect(within(wizard).getByRole("button", { name: "Continue" })).toBeDisabled();
  await user.click(within(wizard).getByRole("button", { name: "Edit settings" }));
  expect(within(wizard).getByText("Step 1 of 4 · Repository")).toBeVisible();
  expect(request.mock.calls.some(([url, init]) => url === "/api/v1/qa-orders/qa-x2" && init?.method === "POST")).toBe(false);
  expect(state.qa).toEqual([]);
});

it("marks an automation that cannot run with the setting to fix", async () => {
  city([], [{ ...storefront, problem: "It names no rig and this city has more than one (demo, other): edit it and choose its rig." }]);
  window.location.hash = "/automations/rules";
  render(<App />);
  const table = await screen.findByRole("table");
  const row = (await within(table).findByText("qa-storefront", { exact: false })).closest("tr") as HTMLElement;
  expect(within(row).getByText("Cannot run")).toHaveAttribute("data-tone", "bad");
  expect(row).toHaveTextContent("Cannot run: It names no rig and this city has more than one (demo, other)");
});
