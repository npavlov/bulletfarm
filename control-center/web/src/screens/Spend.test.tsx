import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { Spend } from "./Spend";

afterEach(() => vi.unstubAllGlobals());

it("opens units of the selected review and preserves unknown cost", async () => {
  const fetch = vi.fn(async (url: string) => {
    const params = new URL(url, "http://localhost").searchParams;
    const group = params.get("group");
    const row = {track:"Code Review", tokens:13, input:13, output:0, cacheRead:0, cacheWrite:0, unpriced:1, costMicrousd:null};
    if (group === "run") return Response.json([{...row,key:"review-7",label:"example/repo #7"}]);
    if (group === "unit" && params.get("run") === "review-7") return Response.json([{...row,key:"triage",label:"Triage assignment"}]);
    return Response.json([]);
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<Spend revision={0} />);
  await user.selectOptions(screen.getByLabelText("Break down by"), "run");
  await user.click(await screen.findByRole("button", {name:"Units of review-7"}));
  expect(await screen.findByText("Triage assignment")).toBeVisible();
  expect(screen.getByText("Unpriced")).toBeVisible();
  await user.click(screen.getByRole("button", {name:"Back to runs and reviews"}));
  expect(await screen.findByText("example/repo #7")).toBeVisible();
});
