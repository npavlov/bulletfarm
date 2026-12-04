import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { ReviewOrders } from "./ReviewOrders";

afterEach(() => vi.unstubAllGlobals());

it("lists a disabled watch and enables it through the control center", async () => {
  let enabled = false;
  const fetch = vi.fn(async (url: string, options: RequestInit = {}) => {
    if (url.startsWith("/api/v1/review-history")) return { ok: true, json: async () => ({ reviews: [], hasMore: false }) };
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

it("creates a disabled watch, edits its filter and confirms removal", async () => {
  const user = userEvent.setup();
  let orders: Record<string, unknown>[] = [];
  const fetch = vi.fn(async (url: string, options: RequestInit = {}) => {
    if (url.startsWith("/api/v1/review-history")) return { ok: true, json: async () => ({ reviews: [], hasMore: false }) };
    if (options.method === "POST" || options.method === "PUT") {
      orders = [{ ...JSON.parse(String(options.body)), name: "review-demo", enabled: false }];
    } else if (options.method === "DELETE") orders = [];
    return { ok: true, json: async () => ({ orders }) };
  });
  vi.stubGlobal("fetch", fetch);
  render(<ReviewOrders />);
  await user.click(await screen.findByRole("button", { name: "Create watch" }));
  await user.click(screen.getByRole("button", { name: "Create disabled watch" }));
  expect(screen.getByText("Enter the repository path.")).toBeVisible();
  await user.type(screen.getByLabelText(/Order name/), "review-demo");
  await user.type(screen.getByRole("textbox", { name: /^Repository/ }), "example/widget");
  await user.click(screen.getByRole("radio", { name: "GitLab" }));
  await user.type(screen.getByLabelText("Authors"), "demo{Enter}");
  await user.click(screen.getByRole("button", { name: "Create disabled watch" }));
  expect(await screen.findByRole("switch")).not.toBeChecked();
  expect(orders[0]).toMatchObject({ forge: "gitlab", repository: "example/widget", filters: { authors: ["demo"] } });
  await user.click(screen.getByRole("button", { name: "Edit watch" }));
  await user.type(screen.getByLabelText("Changed path globs"), "src/*{Enter}");
  await user.click(screen.getByRole("button", { name: "Save watch" }));
  expect(await screen.findByText("Paths: src/*")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Remove watch" }));
  expect(await screen.findByRole("dialog")).toBeVisible();
  expect(orders).toHaveLength(1);
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Remove watch" }));
  expect(await screen.findByText("No review watches")).toBeVisible();
});
