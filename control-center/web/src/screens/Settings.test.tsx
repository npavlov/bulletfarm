import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { Settings } from "./Settings";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

const local = { currentListen: "127.0.0.1:7788", nextListen: "127.0.0.1:7788", startupOverride: false };

it("confirms before opening the panel to the LAN and says a restart applies it", async () => {
  const user = userEvent.setup();
  let settings = { ...local };
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/network" && init?.method === "PUT") {
      settings = { ...settings, nextListen: JSON.parse(String(init.body)).access === "lan" ? "0.0.0.0:7788" : "127.0.0.1:7788" };
    }
    return Response.json(settings);
  });
  vi.stubGlobal("fetch", request);
  render(<Settings tab="access" />);
  const toggle = await screen.findByRole("switch", { name: /Allow LAN access/ });
  await user.click(toggle);
  const dialog = await screen.findByRole("dialog", { name: "Allow LAN access?" });
  expect(dialog).toHaveTextContent("They still need pairing.");
  expect(request.mock.calls.some(([, init]) => init?.method === "PUT")).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Allow LAN access" }));
  expect(await screen.findByText("LAN access turns on at the next start.")).toBeVisible();
  expect(screen.getByText("Restart the control center to apply this change.")).toBeVisible();
  expect(screen.getByRole("switch", { name: /Allow LAN access/ })).toBeChecked();
  await user.click(screen.getByRole("switch", { name: /Allow LAN access/ }));
  expect(await screen.findByRole("dialog", { name: "Turn off LAN access?" })).toHaveTextContent("paired devices lose access");
});

it("lists paired devices in a table and revokes one after confirmation", async () => {
  const user = userEvent.setup();
  let devices = [
    { id: "d1", name: "Phone", pairedAt: "2026-12-01T10:00:00Z", lastSeen: "2026-12-08T09:00:00Z", current: false },
    { id: "d2", name: "Laptop", pairedAt: "2026-12-02T10:00:00Z", current: true },
  ];
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (init?.method === "DELETE") {
      devices = devices.filter(device => !url.endsWith("/" + device.id));
      return new Response(null, { status: 204 });
    }
    return Response.json({ devices });
  });
  vi.stubGlobal("fetch", request);
  render(<Settings tab="devices" />);
  const table = await screen.findByRole("table", { name: "Paired devices" });
  expect(within(table).getByText("This device")).toBeVisible();
  expect(within(table).getByText("Never")).toBeVisible();
  const phone = within(table).getByText("Phone").closest("tr") as HTMLElement;
  await user.click(within(phone).getByRole("button", { name: "Revoke…" }));
  const dialog = await screen.findByRole("dialog", { name: "Revoke device?" });
  expect(request.mock.calls.some(([, init]) => init?.method === "DELETE")).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Revoke device" }));
  expect(await screen.findByText("Revoked Phone. It must pair again to reach the panel.")).toBeVisible();
  await waitFor(() => expect(within(table).queryByText("Phone")).toBeNull());
});

it("pairs a device from the header and explains when the panel is local only", async () => {
  const user = userEvent.setup();
  const invite = { code: "ABCD-EFGH", link: "http://192.0.2.20:7788/pair#ABCD-EFGH", expiresAt: new Date(Date.now() + 300_000).toISOString(),
    modules: [[true, false], [false, true]] };
  const request = vi.fn(async (url: string) => {
    if (url === "/api/v1/devices") return Response.json({ devices: [] });
    if (url === "/api/v1/network") return Response.json(local);
    if (url === "/api/v1/pairings") return Response.json(invite);
    return Response.json({});
  });
  vi.stubGlobal("fetch", request);
  render(<Settings tab="devices" />);
  expect(await screen.findByRole("heading", { name: "No paired devices" })).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Pair a device" }));
  const dialog = await screen.findByRole("dialog", { name: "Pair a device" });
  expect(await within(dialog).findByText(/listens on this machine only/)).toBeVisible();
  expect(within(dialog).getByRole("link", { name: "Open Access settings" })).toHaveAttribute("href", "#/settings/access");
  // One condition, one banner: no code is made that other devices could not open, so no second "Problem" banner.
  expect(request.mock.calls.filter(([url]) => url === "/api/v1/pairings")).toHaveLength(0);
  expect(within(dialog).queryByRole("alert")).toBeNull();
  expect(within(dialog).getAllByRole("button", { name: "Close" })).toHaveLength(1);
});

it("says to restart with -listen city when a startup option sets the address", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/devices" ? Response.json({ devices: [] })
    : url === "/api/v1/network" ? Response.json({ ...local, startupOverride: true }) : Response.json({})));
  render(<Settings tab="devices" />);
  await user.click(await screen.findByRole("button", { name: "Pair a device" }));
  const dialog = await screen.findByRole("dialog", { name: "Pair a device" });
  expect(await within(dialog).findByText(/Restart the control center with -listen city/)).toBeVisible();
  expect(within(dialog).queryByText(/Allow LAN access and restart/)).toBeNull();
});

it.each(["0.0.0.0:7788", "0.0.0.0:9000", "192.0.2.20:7788"])("makes a pairing code when the panel listens on the LAN at %s", async (listen) => {
  const invite = { code: "ABCD-EFGH", link: "http://192.0.2.20:7788/pair#ABCD-EFGH", expiresAt: new Date(Date.now() + 300_000).toISOString(),
    modules: [[true, false], [false, true]] };
  const request = vi.fn(async (url: string) => {
    if (url === "/api/v1/devices") return Response.json({ devices: [] });
    if (url === "/api/v1/network") return Response.json({ ...local, currentListen: listen, nextListen: listen });
    if (url === "/api/v1/pairings") return Response.json(invite);
    return Response.json({});
  });
  vi.stubGlobal("fetch", request);
  render(<Settings tab="devices" />);
  await userEvent.click(await screen.findByRole("button", { name: "Pair a device" }));
  const dialog = await screen.findByRole("dialog", { name: "Pair a device" });
  await waitFor(() => expect(request.mock.calls.filter(([url]) => url === "/api/v1/pairings")).toHaveLength(1));
  expect(within(dialog).queryByText(/listens on this machine only/)).toBeNull();
});

it("keeps this device's default design approval under Preferences", async () => {
  render(<Settings tab="preferences" />);
  expect(screen.getByRole("radio", { name: "Manual" })).toBeChecked();
  expect(screen.getByText(/Night \/ Day toggle under the section list, or at the top on a phone/)).toBeVisible();
  expect(screen.getByRole("tab", { name: "Preferences", selected: true })).toBeVisible();
});
