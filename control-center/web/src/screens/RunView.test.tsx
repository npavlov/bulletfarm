import { render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { RunView } from "./RunView";

afterEach(() => vi.unstubAllGlobals());

it("uses the selected feature progress for its title and actions without listing other runs", async () => {
  const request = vi.fn(async () => Response.json({
    run: { id: "demo-1", title: "Export records", status: "open" }, units: [],
  }));
  vi.stubGlobal("fetch", request);
  const { rerender } = render(<RunView id="demo-1" view="progress" />);
  expect(await screen.findByRole("heading", { name: "Export records" })).toBeVisible();
  expect(screen.getByRole("button", { name: "Abort demo-1" })).toBeEnabled();
  expect(request.mock.calls).toEqual([["/api/v1/runs/demo-1?progressOnly=true", expect.anything()]]);

  rerender(<RunView id="demo-1" view="terminal" />);
  expect(screen.getByRole("heading", { name: "Export records" })).toBeVisible();
  expect(request).toHaveBeenCalledTimes(1);
});

it("makes no run reads for a direct terminal bookmark", () => {
  const request = vi.fn();
  vi.stubGlobal("fetch", request);
  render(<RunView id="demo-2" view="terminal" />);
  expect(screen.getByRole("heading", { name: "demo-2" })).toBeVisible();
  expect(request).not.toHaveBeenCalled();
});
