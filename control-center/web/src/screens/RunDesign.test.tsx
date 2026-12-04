import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { RunDesign } from "./RunDesign";

afterEach(() => vi.unstubAllGlobals());

it("saves changes with the reviewed digest and approves the saved design", async () => {
  let content = "# First design";
  let phase = "awaiting_approval";
  const fetch = vi.fn(async (url: string, init: RequestInit) => {
    if (init.method === "PUT") {
      const edit = JSON.parse(String(init.body));
      expect(edit.sha256).toBe("initial-sha");
      content = edit.content;
    }
    if (url.endsWith("/approve")) phase = "implementing";
    return Response.json({ run_id: "bf-run", phase, plan_generation: 1, content, sha256: "initial-sha" });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<RunDesign run="bf-run" />);
  await user.click(await screen.findByRole("button", { name: "Edit design" }));
  const field = screen.getByRole("textbox", { name: "Design Markdown" });
  await user.clear(field);
  await user.type(field, "# Revised design");
  await user.click(screen.getByRole("button", { name: "Save design" }));
  expect(await screen.findByRole("heading", { name: "Revised design" })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Approve design" }));
  expect(await screen.findByText("implementing")).toBeVisible();
  expect(fetch.mock.calls.some(([url]) => url === "/api/v1/runs/bf-run/approve")).toBe(true);
});

it("includes the operator note when returning a design", async () => {
  const fetch = vi.fn(async (url: string, init: RequestInit) => {
    if (url.endsWith("/send-back")) expect(JSON.parse(String(init.body))).toEqual({ note: "Specify ordering" });
    return Response.json({ run_id: "bf-run", phase: "awaiting_approval", content: "# Design", plan_generation: 1 });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<RunDesign run="bf-run" />);
  const button = await screen.findByRole("button", { name: "Send back to Architect" });
  expect(button).toBeDisabled();
  await user.type(screen.getByRole("textbox", { name: "Revision note" }), "Specify ordering");
  await user.click(button);
  expect(fetch.mock.calls.some(([url]) => url.endsWith("/send-back"))).toBe(true);
});
