import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { Maintenance } from "./Maintenance";

afterEach(() => vi.unstubAllGlobals());

it("shows the host backup filename and asks before deleting history or worktrees", async () => {
  const user = userEvent.setup();
  let stale = [{ path: "/rig/run", branch: "bulletfarm/run-abc", run_id: "abc", unit_id: "" }];
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url.endsWith("/backups")) return Response.json({ filename: "snapshot.db" });
    if (init?.method === "DELETE") {
      if (url.endsWith("/stale-worktrees")) stale = [];
      return new Response(null, { status: 204 });
    }
    return Response.json({ worktrees: stale });
  });
  vi.stubGlobal("fetch", fetch);
  render(<Maintenance />);
  expect(await screen.findByText("/rig/run")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Back up database" }));
  expect(await screen.findByText(/Saved snapshot.db/)).toBeVisible();

  await user.click(screen.getByRole("button", { name: "Reset derived history" }));
  const reset = await screen.findByRole("dialog");
  expect(fetch.mock.calls.some(([, init]) => init?.method === "DELETE")).toBe(false);
  await user.click(within(reset).getByRole("button", { name: "Cancel" }));
  expect(screen.queryByRole("dialog")).toBeNull();

  await user.click(screen.getByRole("button", { name: "Reset derived history" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Reset history" }));
  expect(await screen.findByText("Derived history reset.")).toBeVisible();
  expect(fetch).toHaveBeenCalledWith("/api/v1/maintenance/history", { method: "DELETE" });

  await user.click(screen.getByRole("button", { name: "Clean stale worktrees" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Clean worktrees" }));
  expect(await screen.findByText("No stale worktrees in this rig.")).toBeVisible();
  expect(fetch).toHaveBeenCalledWith("/api/v1/maintenance/stale-worktrees", { method: "DELETE" });
});
