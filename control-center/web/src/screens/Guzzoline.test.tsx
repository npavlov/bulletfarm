import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { Guzzoline } from "./Guzzoline";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

it("adds a model price from the header in a dialog that states the re-costing", async () => {
  const user = userEvent.setup();
  let prices = [{ model: "example/large", input: "3", output: "15", cacheRead: "0.3", cacheWrite: "3.75" }];
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/prices" && init?.method === "PUT") {
      const price = JSON.parse(String(init.body));
      prices = [...prices, price];
      return Response.json(price);
    }
    return Response.json(prices);
  });
  vi.stubGlobal("fetch", request);
  render(<Guzzoline tab="prices" query="" />);
  const table = await screen.findByRole("table", { name: "Model prices, USD per million tokens" });
  expect(within(table).getByText("example/large")).toBeVisible();
  expect(screen.getByRole("tab", { name: "Prices", selected: true })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Add price" }));
  const dialog = await screen.findByRole("dialog", { name: "Add price" });
  const save = within(dialog).getByRole("button", { name: "Save price and re-cost history" });
  expect(save).toBeDisabled();
  await user.type(within(dialog).getByLabelText("Model"), "example/small");
  for (const label of ["Input", "Output", "Cache read", "Cache write"]) await user.type(within(dialog).getByLabelText(label), "1");
  // A rate the server would refuse is marked on its field before anything is sent.
  const input = within(dialog).getByLabelText("Input");
  await user.clear(input);
  await user.type(input, "-3");
  expect(input).toHaveAttribute("aria-invalid", "true");
  expect(within(dialog).getByText(/nonnegative amount below 1000000 with up to six decimal places/)).toBeVisible();
  expect(save).toBeDisabled();
  await user.clear(input);
  await user.type(input, "1.25");
  expect(input).not.toHaveAttribute("aria-invalid", "true");
  await user.click(save);
  expect(await screen.findByText("Price for example/small saved; recorded usage is re-costed.")).toBeVisible();
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(within(table).getByText("example/small")).toBeVisible();

  await user.click(within(within(table).getByText("example/large").closest("tr") as HTMLElement).getByRole("button", { name: "Edit" }));
  const edit = await screen.findByRole("dialog", { name: "Edit price" });
  expect(within(edit).getByLabelText("Model")).toHaveAttribute("readonly");
});

it("puts Edit limits in the header of the Budgets tab and Formulas in a tab of its own", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    if (url === "/api/v1/runs") return Response.json({ runs: [] });
    if (url.startsWith("/api/v1/usage/report")) return Response.json({ formulas: [], unattributed: { observations: 0, tokens: 0, input: 0, output: 0, cacheRead: 0, cacheWrite: 0, costMicrousd: null, unpriced: 0 }, cityAgents: { observations: 0, tokens: 0, input: 0, output: 0, cacheRead: 0, cacheWrite: 0, costMicrousd: null, unpriced: 0 }, handoffMethod: "Claim to first response." });
    return Response.json([{ scope: "run", run: "", used: 0, limit: 0, status: "unlimited", override: false }]);
  }));
  const view = render(<Guzzoline tab="budgets" query="" />);
  expect(await screen.findByRole("button", { name: "Edit limits" })).toBeVisible();
  view.rerender(<Guzzoline tab="formulas" query="" />);
  expect(await screen.findByText("No imported formula executions.")).toBeVisible();
  expect(screen.queryByRole("button", { name: "Edit limits" })).toBeNull();
  expect(screen.getByText("Claim to first response.")).toBeVisible();
});
