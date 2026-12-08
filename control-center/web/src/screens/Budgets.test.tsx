import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { BudgetWarnings, Budgets } from "./Budgets";

afterEach(() => vi.unstubAllGlobals());

function EditableBudgets() {
  const [editing, setEditing] = useState(false);
  return <>
    <button type="button" onClick={() => setEditing(true)}>Edit limits</button>
    <Budgets editing={editing} onEditClose={() => setEditing(false)} />
  </>;
}

it("shows meters and states, and raises a limit in the Edit limits dialog", async () => {
  let limit = 100;
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/runs") return Response.json({ runs: [{ id: "demo-1", title: "Export records", status: "open", progress: { closed: 0, total: 1 } }] });
    if (init?.method === "PUT") {
      limit = JSON.parse(String(init.body)).limit;
      return new Response(null, { status: 204 });
    }
    return Response.json([{ scope: "day", run: "", used: 80, limit, status: limit === 100 ? "warning" : "ok", override: false }]);
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<EditableBudgets />);
  expect(await screen.findByRole("meter", { name: "Today (UTC)" })).toHaveAttribute("aria-valuenow", "80");
  expect(screen.getByText("Close to limit")).toHaveAttribute("data-tone", "wait");
  expect(screen.getByRole("option", { name: "Export records · demo-1" })).toBeInTheDocument();
  await user.click(screen.getByRole("button", { name: "Edit limits" }));
  const dialog = await screen.findByRole("dialog");
  await user.selectOptions(within(dialog).getByLabelText("Budget"), "day");
  const field = within(dialog).getByLabelText(/Token limit/);
  expect(field).toHaveValue(100);
  await user.clear(field);
  await user.type(field, "200");
  await user.click(within(dialog).getByRole("button", { name: "Save limit" }));
  expect(await screen.findByText("Token limit for today (utc) set to 200.")).toBeVisible();
  expect(fetch.mock.calls.some(([, init]) => init?.body === JSON.stringify({ scope: "day", limit: 200 }))).toBe(true);
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(await screen.findByText("Within budget")).toBeVisible();
});

it("keeps a failed save in the dialog with its detail", async () => {
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/runs") return Response.json({ runs: [] });
    if (init?.method === "PUT") return Response.json({ error: "bad_request", message: "Limit too large.", detail: "limit 9 exceeds the maximum" }, { status: 400 });
    return Response.json([{ scope: "run", run: "", used: 0, limit: 0, status: "unlimited", override: false }]);
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<EditableBudgets />);
  expect((await screen.findAllByText("Unlimited")).length).toBeGreaterThan(0);
  await user.click(screen.getByRole("button", { name: "Edit limits" }));
  const dialog = await screen.findByRole("dialog");
  await user.type(within(dialog).getByLabelText(/Token limit/), "9");
  await user.click(within(dialog).getByRole("button", { name: "Save limit" }));
  expect(await within(dialog).findByRole("alert")).toHaveTextContent("Limit too large.");
  expect(within(dialog).getByText("Technical details")).toBeInTheDocument();
});

it("shows one global warning with an Edit limits call to action", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json([
    { scope: "day", run: "", used: 82, limit: 100, status: "warning", override: false },
    { scope: "witness", run: "", used: 100, limit: 100, status: "exhausted", override: false },
  ])));
  render(<BudgetWarnings />);
  expect(await screen.findByRole("link", { name: "Edit limits" })).toHaveAttribute("href", "#/guzzoline/budgets");
  expect(screen.getAllByRole("alert")).toHaveLength(1);
  expect(screen.getByRole("alert")).toHaveTextContent(/Code Review today \(UTC\) has used 100 of 100 tokens\. Raise the limit/);
  expect(screen.getByRole("alert")).toHaveTextContent("1 more budget is close to or over the limit.");
});
