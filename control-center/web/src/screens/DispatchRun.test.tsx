import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { DispatchRun } from "./DispatchRun";

afterEach(() => vi.unstubAllGlobals());

it("starts a feature from the chosen spec, mode and crew cap", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const fetch = vi.fn(async (_url: string, init: RequestInit) => {
    expect(JSON.parse(String(init.body))).toEqual({ spec: "specs/records", mode: "automatic", max_hands: 2 });
    return Response.json({ run_id: "demo-123", phase: "planning" }, {status: 201});
  });
  vi.stubGlobal("fetch", fetch);
  render(<DispatchRun onStarted={started} />);
  const button = screen.getByRole("button", {name: "Start run"});
  expect(button).toBeDisabled();
  await user.type(screen.getByRole("textbox", {name: "Specification"}), "specs/records");
  await user.click(screen.getByRole("radio",{name:"Automatic"}));
  const cap = screen.getByRole("spinbutton", {name: "Maximum Hands"});
  await user.clear(cap);
  await user.type(cap,"2");
  await user.click(button);
  expect(started).toHaveBeenCalledWith("demo-123");
  expect(fetch.mock.calls[0]?.[0]).toBe("/api/v1/runs");
});
