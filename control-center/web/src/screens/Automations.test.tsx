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
    const match = /^\/api\/v1\/(review|qa)-orders(?:\/([^/?]+))?(\/enabled)?/.exec(url);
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
      return Response.json({ order: body.order, status: body.dryRun ? "preview" : "started",
        changes: [{ number: 7, title: "Add export", url: "https://example.test/acme/widgets/pull/7", ...(body.dryRun ? {} : { beadId: "review-run-7" }) }] });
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
  expect(within(wizard).getByText("Step 1 of 4 · Repository")).toBeVisible();
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText("Enter the repository path.")).toBeVisible();
  await user.type(within(wizard).getByRole("textbox", { name: /^Name/ }), "example");
  expect(within(wizard).getByText("Saved as review-example in the city's orders/.")).toBeVisible();
  await user.type(within(wizard).getByRole("textbox", { name: /^Repository/ }), "example/widgets");
  await user.click(within(wizard).getByRole("radio", { name: "GitLab" }));
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  await user.type(within(wizard).getByLabelText("Changed path globs"), "ui/**{Enter}");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  expect(within(wizard).getByText("Step 3 of 4 · How to review")).toBeVisible();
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
  const { state } = city();
  window.location.hash = "/automatizations/new/qa";
  render(<App />);
  const wizard = await screen.findByRole("dialog");
  await waitFor(() => expect(window.location.hash).toBe("#/automations/new/qa"));
  await user.type(within(wizard).getByRole("textbox", { name: /^Name/ }), "qa-example");
  await user.type(within(wizard).getByRole("textbox", { name: /^Repository/ }), "example/widgets");
  await user.type(within(wizard).getByLabelText("Rig"), "demo");
  await user.click(within(wizard).getByRole("button", { name: "Continue" }));
  await user.type(within(wizard).getByLabelText(/Check every/), "10m");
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
  expect(within(edit).getByRole("textbox", { name: /^Name/ })).toHaveAttribute("readonly");
  await user.click(within(edit).getByRole("button", { name: "Continue" }));
  await user.clear(within(edit).getByLabelText(/Check every/));
  await user.type(within(edit).getByLabelText(/Check every/), "15m");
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
  await user.click(within(dialog).getByRole("button", { name: "Preview" }));
  expect(await within(dialog).findByText("1 eligible change.")).toBeVisible();
  await user.type(within(dialog).getByRole("textbox", { name: /Change number/ }), "7");
  await user.click(within(dialog).getByRole("checkbox"));
  await user.click(within(dialog).getByRole("button", { name: "Start review" }));
  expect(await screen.findByText("Code Review started for github.com/acme/widgets 7.")).toBeVisible();
  expect(within(dialog).getByRole("link", { name: "Open run" })).toHaveAttribute("href", "#/runs/review-run-7");
  const calls = request.mock.calls.filter(([url]) => url === "/api/v1/reviews/dispatch");
  expect(JSON.parse(String(calls[1]?.[1]?.body))).toEqual({ order: "review-widgets", change: "7", dryRun: false, force: true });
});

it("shows a paused rule as one banner on the Rules tab and resumes it after confirmation", async () => {
  const user = userEvent.setup();
  const { state, request } = city([{ ...widgets, enabled: false, pauseReason: "3 consecutive review failures" }]);
  window.location.hash = "/automations/rules";
  render(<App />);
  const banner = await screen.findByRole("alert");
  expect(banner).toHaveTextContent("Code Review for github.com/acme/widgets is paused after 3 consecutive review failures.");
  expect(within(screen.getByRole("table", { name: "Automation rules" })).getByText("Paused")).toHaveAttribute("data-tone", "bad");
  // The global pause banner stays away from Automations: no pausedOnly read here.
  expect(request.mock.calls.some(([url]) => String(url).includes("pausedOnly"))).toBe(false);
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
  expect(within(table).getByRole("link", { name: "Automation" })).toHaveAttribute("href", "#/automations/rules?q=review-widgets");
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
