import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { ReviewOrders } from "./ReviewOrders";

afterEach(() => vi.unstubAllGlobals());

it("lists a disabled watch and enables it through the control center", async () => {
  let enabled = false;
  const fetch = vi.fn(async (_url: string, options: RequestInit = {}) => {
    if (options.method === "PUT") enabled = JSON.parse(String(options.body)).enabled;
    return {
      ok: true,
      json: async () => ({ orders: [{ name: "review-demo", forge: "github", host: "github.com", repository: "example/widget", mode: "report", enabled, filters: { authors: ["demo"] } }] }),
    };
  });
  vi.stubGlobal("fetch", fetch);
  render(<ReviewOrders />);
  const toggle = await screen.findByRole("switch", { name: /example\/widget/ });
  expect(toggle).not.toBeChecked();
  expect(screen.getByText("Authors: demo")).toBeVisible();
  await userEvent.click(toggle);
  await waitFor(() => expect(toggle).toBeChecked());
  expect(fetch).toHaveBeenCalledWith("/api/v1/review-orders/review-demo/enabled", expect.objectContaining({ method: "PUT", body: '{"enabled":true}' }));
});
