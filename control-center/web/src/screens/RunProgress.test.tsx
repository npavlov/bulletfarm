import { render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { RunProgress } from "./RunProgress";

afterEach(() => vi.unstubAllGlobals());

it("shows dispatch settings only when the run recorded them", async () => {
  vi.stubGlobal("fetch", vi.fn()
    .mockResolvedValueOnce(Response.json({ run: { status: "open" }, units: [], flow: "full", mode: "manual" }))
    .mockResolvedValueOnce(Response.json({ run: { status: "closed" }, units: [] })));
  const { rerender } = render(<RunProgress run="bf-new" />);
  expect(await screen.findByText("manual")).toBeVisible();
  expect(screen.getByText("full")).toBeVisible();
  rerender(<RunProgress run="bf-legacy" />);
  expect(await screen.findByText("closed")).toBeVisible();
  expect(screen.queryByText("Dispatch mode")).toBeNull();
  expect(screen.queryByText("Flow")).toBeNull();
});
