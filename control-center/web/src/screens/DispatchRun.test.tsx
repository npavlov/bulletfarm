import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { DispatchRun } from "./DispatchRun";

afterEach(() => vi.unstubAllGlobals());

it("starts a feature from the chosen spec, approval mode with automatic role selection", async () => {
  const user = userEvent.setup();
  const started = vi.fn();
  const fetch = vi.fn(async (_url: string, init: RequestInit) => {
    expect(JSON.parse(String(init.body))).toEqual({ spec: "specs/records", mode: "automatic", flow: "full" });
    return Response.json({ run_id: "demo-123", phase: "planning" }, {status: 201});
  });
  vi.stubGlobal("fetch", fetch);
  render(<DispatchRun onStarted={started} />);
  const button = screen.getByRole("button", {name: "Start feature"});
  expect(button).toBeDisabled();
  await user.type(screen.getByRole("textbox", {name: "Specification"}), "specs/records");
  await user.click(screen.getByRole("radio",{name:"Automatic"}));
  expect(screen.queryByRole("spinbutton")).not.toBeInTheDocument();
  expect(screen.queryByRole("checkbox", {name: "Run Tester"})).not.toBeInTheDocument();
  await user.click(button);
  expect(started).toHaveBeenCalledWith("demo-123");
  expect(fetch.mock.calls[0]?.[0]).toBe("/api/v1/runs");
});

it("can dispatch Solo without a Tester", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async (_url: string, init: RequestInit) => {
    expect(JSON.parse(String(init.body))).toMatchObject({flow:"direct", tester:false});
    return Response.json({run_id:"bf-direct"}, {status:201});
  });
  vi.stubGlobal("fetch", fetch);
  render(<DispatchRun onStarted={() => {}} />);
  await user.type(screen.getByRole("textbox", {name:"Specification"}),"specs/report");
  await user.click(screen.getByRole("radio",{name:"Direct"}));
  expect(screen.queryByRole("spinbutton",{name:"Maximum Hands"})).not.toBeInTheDocument();
  await user.click(screen.getByRole("checkbox",{name:"Run Tester"}));
  await user.click(screen.getByRole("button",{name:"Start feature"}));
  expect(fetch).toHaveBeenCalledTimes(1);
});
