import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { ManualReview } from "./ManualReview";

afterEach(() => vi.unstubAllGlobals());
it("previews the order and starts an explicit force review", async () => {
  const fetch = vi.fn(async (_path: string, init: RequestInit) => {
    const input = JSON.parse(String(init.body));
    return { ok: true, json: async () => ({order: "review-demo", status: input.dryRun ? "preview" : "started", changes: []}) };
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<ManualReview order="review-demo" onClose={() => {}} />);
  expect(screen.getByRole("button", {name:"Start review"})).toBeDisabled();
  await user.click(screen.getByRole("button",{name:"Preview"}));
  expect(await screen.findByText("0 eligible changes.")).toBeVisible();
  await user.type(screen.getByRole("textbox"),"7");
  await user.click(screen.getByRole("checkbox"));
  await user.click(screen.getByRole("button",{name:"Start review"}));
  expect(await screen.findByText("Review started.")).toBeVisible();
  expect(JSON.parse(String(fetch.mock.calls[1]?.[1].body))).toEqual({order:"review-demo",change:"7",dryRun:false,force:true});
});
