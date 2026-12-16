import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import type { components } from "../api/schema";
import { renderWithToasts as render } from "../test/render";
import { CityPack } from "./CityPack";

type Pack = components["schemas"]["CityPack"];

afterEach(() => vi.unstubAllGlobals());

const pinned: Pack = {
  packState: "pinned", source: "/opt/Cellar/bulletfarm/0.1.0/pack", version: "0.1.0",
  installed: "/opt/bulletfarm/current", installedVersion: "0.2.0", activeRuns: [],
};

function stub(pack: Pack, post: () => Response) {
  const fetch = vi.fn(async (_url: string, init?: RequestInit) => init?.method === "POST" ? post() : Response.json(pack));
  vi.stubGlobal("fetch", fetch);
  return fetch;
}

it("moves the city to the installed pack after confirming, and says what preflight found", async () => {
  const user = userEvent.setup();
  const fetch = stub(pinned, () => Response.json({
    pack: { ...pinned, packState: "current", source: pinned.installed, version: "0.2.0" },
    changes: ["pack.toml names /opt/bulletfarm/current"], next: ["start the city"], ready: false,
    checks: [{ name: "forge", ok: false, detail: "gh is not logged in", fix: "run gh auth login" }],
  }));
  const onMoved = vi.fn();
  render(<CityPack onMoved={onMoved} />);
  expect(await screen.findByText("Pinned to one version")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Move to installed version…" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Move city" }));
  expect(await screen.findByText("The city uses the installed Bullet Farm, but 1 preflight check failed.")).toBeVisible();
  expect(screen.getByText("Follows upgrades")).toBeVisible();
  expect(fetch).toHaveBeenCalledWith("/api/v1/city/pack", expect.objectContaining({ method: "POST", body: JSON.stringify({ force: false }) }));
  expect(onMoved).toHaveBeenCalledOnce();
});

it("names the runs in flight and what they lose, and keeps the dialog open on a refusal", async () => {
  const user = userEvent.setup();
  const fetch = stub({ ...pinned, activeRuns: ["demo-run"] },
    () => Response.json({ error: "city_upgrade_refused", message: "Could not move the city: another setup holds the city." }, { status: 409 }));
  render(<CityPack onMoved={vi.fn()} />);
  await user.click(await screen.findByRole("button", { name: "Move to installed version…" }));
  const dialog = screen.getByRole("dialog");
  expect(within(dialog).getByText(/In flight: demo-run\. Changing the pack restarts their agents/)).toBeVisible();
  await user.click(within(dialog).getByRole("button", { name: "Move city anyway" }));
  expect(await within(dialog).findByText(/another setup holds the city/)).toBeVisible();
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/city/pack", expect.objectContaining({ body: JSON.stringify({ force: true }) }));
});
