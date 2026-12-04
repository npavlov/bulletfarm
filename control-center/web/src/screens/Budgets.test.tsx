import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { BudgetWarnings, Budgets } from "./Budgets";

afterEach(() => vi.unstubAllGlobals());

it("warns about measured run usage and sends an increased token limit", async () => {
  let limit = 100;
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method === "PUT") limit = JSON.parse(String(init.body)).limit;
    return Response.json([{scope:"day", run:"", used:80, limit, status:limit===100 ? "warning" : "ok", override:false}]);
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<Budgets />);
  expect(await screen.findByText(/80 of 100 tokens/)).toBeVisible();
  expect(fetch).toHaveBeenCalledTimes(1);
  expect(await screen.findByRole("meter",{name:"Today (UTC)"})).toHaveAttribute("aria-valuenow","80");
  await user.selectOptions(screen.getByLabelText("Budget to change"),"day");
  await user.type(screen.getByLabelText("Token limit"),"200");
  await user.click(screen.getByRole("button",{name:"Save limit"}));
  expect(await screen.findByText("Saved the token limit.")).toBeVisible();
  expect(fetch.mock.calls.some(([,init])=>init?.body===JSON.stringify({scope:"day",limit:200}))).toBe(true);
  expect(screen.queryByText(/80 of 100 tokens/)).toBeNull();
});


it("links global warnings to budget settings", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json([
    { scope:"day", used:82, limit:100, status:"warning" },
  ])));
  render(<BudgetWarnings />);
  expect(await screen.findByRole("link", {name:"Manage budget"})).toHaveAttribute("href", "#/guzzoline/budgets");
});
