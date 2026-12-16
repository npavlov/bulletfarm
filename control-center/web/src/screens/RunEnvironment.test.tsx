import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { RunEnvironment } from "./RunEnvironment";

afterEach(() => vi.unstubAllGlobals());

const localBuild = 'schema = 1\nlanguages = []\n\n[surfaces]\napp = ["app/**"]\n\n[commands]\nstart = "./start"\nstop = "./stop"\n\n[environment]\nhealth = "./ready"\nurl = "http://127.0.0.1:{port}/"\n';

/** The rig's profile: a draft on screen, and the confirmed text the local build uses. */
function profile(text: string) {
  return { state: "draft", source: "draft", profile: "schema = 1\n", profile_sha256: "a", parsed: null, invalid: null,
    verification: null, confirmed: { profile: text, profile_sha256: "b" }, rig_revision: "c", verification_run: null, discovery: null };
}

it("starts the local build, and stops it only after confirming its isolated data is removed", async () => {
  let running = false;
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/profile") return Response.json(profile(localBuild));
    if (init?.method === "PUT") running = true;
    if (init?.method === "DELETE") running = false;
    return Response.json({ runId: "bf-one", state: running ? "running" : "stopped", log: running ? "Ready for requests" : "", message: "", url: running ? "http://127.0.0.1:4001/" : "" });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  renderWithToasts(<RunEnvironment run="bf-one" title="Export records" />);
  expect(await screen.findByText("Stopped")).toHaveAttribute("data-tone", "idle");
  await user.click(screen.getByRole("button", { name: "Start local build" }));
  expect(await screen.findByRole("link", { name: /Open local build/ })).toHaveAttribute("href", "http://127.0.0.1:4001/");
  expect(screen.getByText("Running")).toHaveAttribute("data-tone", "ok");
  expect(await screen.findByText("Ready for requests")).toBeVisible();
  expect(screen.getByText("Local build of Export records is starting.")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Stop local build…" }));
  expect(fetch.mock.calls.some(([, init]) => init?.method === "DELETE")).toBe(false);
  expect(screen.getByRole("dialog", { name: "Stop local build?" })).toHaveTextContent(/isolated data is removed/);
  await user.click(screen.getByRole("button", { name: "Stop local build" }));
  expect(await screen.findByRole("button", { name: "Start local build" })).toBeVisible();
  expect(fetch.mock.calls.every(([url]) => url === "/api/v1/runs/bf-one/environment" || url === "/api/v1/profile")).toBe(true);
});

it("names why a local build cannot start, with the command output behind Technical details", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string, init?: RequestInit) => url === "/api/v1/profile" ? Response.json(profile(localBuild))
    : init?.method === "PUT"
      ? Response.json({ error: "preview_unavailable", message: "Could not start the local build: no assigned run worktree.",
        detail: "gc bulletfarm env start: exit status 1\nbulletfarm: env: no assigned run worktree" }, { status: 409 })
      : Response.json({ runId: "bf-one", state: "stopped", log: "", message: "", url: "" })));
  const user = userEvent.setup();
  renderWithToasts(<RunEnvironment run="bf-one" title="Export records" />);
  await user.click(await screen.findByRole("button", { name: "Start local build" }));
  expect(await screen.findByText("Could not start the local build: no assigned run worktree.")).toBeVisible();
  expect(screen.queryByText(/Gas City did not complete/)).toBeNull();
  await user.click(screen.getByText("Technical details"));
  expect(screen.getByText(/exit status 1/)).toBeVisible();
});

it.each([
  ["describes no local build", profile('schema = 1\nlanguages = []\n\n[surfaces]\napp = ["app/**"]\n\n[commands]\nstart = "./start"\n'),
    /does not describe a local build/],
  ["is missing", { ...profile(""), confirmed: null }, /no confirmed project profile/],
])("does not offer Start when the confirmed profile %s, and links to Settings › Project", async (_case, body, words) => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/profile" ? Response.json(body)
    : Response.json({ runId: "bf-one", state: "stopped", log: "", message: "", url: "" })));
  renderWithToasts(<RunEnvironment run="bf-one" title="Export records" />);
  expect(await screen.findByText(words)).toBeVisible();
  expect(screen.getByRole("link", { name: "Open project profile" })).toHaveAttribute("href", "#/settings/project");
  expect(screen.queryByRole("button", { name: "Start local build" })).toBeNull();
  expect(screen.getByText("Stopped")).toBeVisible();
});

const stopped = (state = "stopped") => vi.fn(async (url: string) => url === "/api/v1/profile" ? Response.json(profile(localBuild))
  : Response.json({ runId: "bf-one", state, log: "", message: "", url: "" }));

it("starts the local build of a finished run whose change is still open", async () => {
  const fetch = stopped();
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  const view = renderWithToasts(<RunEnvironment run="bf-one" title="Export records" finished />);
  expect(await screen.findByText("Stopped")).toBeVisible();
  // Not before the server says whether it can.
  expect(screen.queryByRole("button", { name: "Start local build" })).toBeNull();
  view.rerender(<RunEnvironment run="bf-one" title="Export records" finished offer={{ available: true }} />);
  await user.click(await screen.findByRole("button", { name: "Start local build" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/bf-one/environment", expect.objectContaining({ method: "PUT" }));
});

it.each(["its change is merged; run the project from main instead", "the run's worktree was removed"])(
  "offers no Start on a finished run when %s, and still stops a build left running", async reason => {
    let state = "running";
    vi.stubGlobal("fetch", vi.fn(async (url: string, init?: RequestInit) => {
      if (url === "/api/v1/profile") return Response.json(profile(localBuild));
      if (init?.method === "DELETE") state = "stopped";
      return Response.json({ runId: "bf-one", state, log: "", message: "", url: "" });
    }));
    const user = userEvent.setup();
    renderWithToasts(<RunEnvironment run="bf-one" title="Export records" finished offer={{ available: false, reason }} />);
    await user.click(await screen.findByRole("button", { name: "Stop local build…" }));
    await user.click(screen.getByRole("button", { name: "Stop local build" }));
    expect(await screen.findByText(`This run's local build cannot start: ${reason}.`)).toBeVisible();
    expect(screen.queryByRole("button", { name: "Start local build" })).toBeNull();
  });
