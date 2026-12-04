import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { RunEnvironment } from "./RunEnvironment";

afterEach(() => vi.unstubAllGlobals());

it("starts and stops the selected run while displaying its URL and log", async () => {
  let running = false;
  const fetch = vi.fn(async (_url: string, {method}: RequestInit) => {
    if (method === "PUT") running = true;
    if (method === "DELETE") running = false;
    return Response.json({runId: "bf-one", state: running ? "running" : "stopped", log: running ? "Ready for requests" : "", message:"", url: running ? "http://127.0.0.1:4001/" : ""});
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<RunEnvironment run="bf-one" />);
  await user.click(await screen.findByRole("button", {name: "Start preview"}));
  expect(await screen.findByRole("link", {name: /Open local build/})).toHaveAttribute("href", "http://127.0.0.1:4001/");
  expect(await screen.findByText("Ready for requests")).toBeVisible();
  await user.click(screen.getByRole("button", {name: "Stop preview"}));
  expect(await screen.findByRole("button", {name: "Start preview"})).toBeVisible();
  expect(fetch.mock.calls.every(([url]) => url === "/api/v1/runs/bf-one/environment")).toBe(true);
});
