import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { GateActions } from "./GateActions";

afterEach(() => vi.unstubAllGlobals());

const gate = { id: "rec", controlId: "iteration-2", step: "test", unit: "api", attempt: 2, status: "pending" };

it("retries the exact pending attempt only after confirming its cost", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({ outcome: "pass" }));
  vi.stubGlobal("fetch", fetch);
  const changed = vi.fn();
  renderWithToasts(<GateActions run="demo-1" gate={gate} onChange={changed} />);
  await user.click(screen.getByRole("button", { name: "Retry gate…" }));
  expect(fetch).not.toHaveBeenCalled();
  expect(screen.getByRole("dialog", { name: "Retry this gate?" })).toHaveTextContent(/test gate for unit api, attempt 2.*spends tokens/);
  await user.click(screen.getByRole("button", { name: "Retry gate" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/gates/iteration-2/retry", { method: "POST" });
  expect(changed).toHaveBeenCalledOnce();
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(await screen.findByText("Retried the test gate for unit api, attempt 2: pass.")).toBeVisible();
});

it("submits the exact attempt and requires a reason for skipping it", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({ outcome: "skipped" }));
  vi.stubGlobal("fetch", fetch);
  const changed = vi.fn();
  renderWithToasts(<GateActions run="demo-1" gate={gate} onChange={changed} />);
  await user.click(screen.getByRole("button", { name: "Skip gate…" }));
  await user.click(screen.getByRole("button", { name: "Record skip" }));
  expect(fetch).not.toHaveBeenCalled();
  expect(screen.getByRole("alert")).toHaveTextContent("Enter a reason");
  await user.type(screen.getByRole("textbox", { name: "Reason for skipping" }), "Fixture unavailable");
  await user.click(screen.getByRole("button", { name: "Record skip" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/gates/iteration-2/skip", expect.objectContaining({ method: "POST", body: JSON.stringify({ reason: "Fixture unavailable" }) }));
  expect(changed).toHaveBeenCalledOnce();
});

it("renders nothing for a gate that waits for no one", () => {
  const { container } = renderWithToasts(<GateActions run="demo-1" gate={{ ...gate, controlId: undefined }} onChange={vi.fn()} />);
  expect(container.querySelector("button")).toBeNull();
});
