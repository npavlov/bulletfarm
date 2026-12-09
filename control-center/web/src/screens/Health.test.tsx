import { screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import type { operations } from "../api/schema";
import { renderWithToasts as render } from "../test/render";
import { Health } from "./Health";

type HealthRead = operations["getHealth"]["responses"][200]["content"]["application/json"];
type Readiness = operations["getReadiness"]["responses"][200]["content"]["application/json"];

afterEach(() => vi.unstubAllGlobals());

function fixture(): HealthRead {
  const growth = (deltaBytes: number) => ({
    available: true, samples: 2, from: "2026-01-01T00:00:00Z", to: "2026-01-01T01:00:00Z", deltaBytes,
    detail: "Measured between the oldest retained sample and the latest sample.",
  });
  const group = (id: "runtime" | "sessions" | "service-log" | "backups", label: string, sizeBytes: number) => ({
    id, label, location: id === "service-log" ? "bulletfarm-cc.log" : `.gc/${id}`, status: "ok" as const,
    files: 2, sizeBytes, growth: growth(100),
  });
  return {
    status: "ok", version: "1.2.3",
    gc: { ok: true, version: "1.5.1" }, city: { ok: true, detail: "The rig's bead store answered a read." }, store: { ok: true },
    storage: {
      status: "ok", checkedAt: "2026-01-01T01:00:00Z",
      database: {
        status: "ok", sizeBytes: 4096, mainBytes: 3072, walBytes: 1024, journalMode: "wal", schemaVersion: 5,
        objectsStatus: "ok", objects: [
          { name: "token_usage", kind: "table", sizeBytes: 2048 },
          { name: "token_usage_run", kind: "index", sizeBytes: 1024 },
        ], growth: growth(1024),
      },
      artifacts: { status: "ok", groups: [
        group("runtime", "Runtime artifacts", 500), group("sessions", "Session artifacts", 400),
        group("service-log", "Service log", 300), group("backups", "Database backups", 200),
      ] },
      maintenance: {
        historyRetention: "Derived history is retained until an operator resets it.",
        sampleRetention: "Hourly storage samples are retained for 30 days.",
        logRotation: "Not configured; the service log is truncated manually.",
        backupCount: 1, backupsBytes: 200, lastBackupAt: "2026-01-01T00:30:00Z",
      },
    },
  };
}

function okWorktrees(stale: { path: string; branch: string; run_id: string; unit_id: string }[]) {
  return Response.json({ worktrees: stale });
}

function notRun(): Readiness {
  return { running: false, sources: [
    { id: "doctor", label: "Doctor", command: "bulletfarm doctor", state: "notRun", checks: [] },
    { id: "preflight", label: "Preflight", command: "gc bulletfarm preflight", state: "notRun", checks: [] },
  ] };
}

it("shows measured storage and backs up the database from the header", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async (url: string) => {
    if (url === "/api/v1/health") return Response.json(fixture());
    if (url.endsWith("/backups")) return Response.json({ filename: "snapshot.db" });
    return okWorktrees([]);
  });
  vi.stubGlobal("fetch", fetch);
  render(<Health tab="storage" />);
  expect((await screen.findAllByText("4.0 KiB")).length).toBeGreaterThan(0);
  expect(screen.getByText("token_usage_run")).toBeVisible();
  expect(screen.getByText("Runtime artifacts")).toBeVisible();
  expect(screen.getByRole("heading", { level: 1, name: "Health" }).parentElement).toHaveTextContent("OK");
  expect(screen.getByText(/^Live/)).toBeVisible();
  expect(fetch.mock.calls.some(([url]) => String(url).endsWith("/stale-worktrees"))).toBe(false);
  await user.click(screen.getByRole("button", { name: "Back up database" }));
  expect(await screen.findByText("Backup saved: snapshot.db.")).toBeVisible();
  expect(fetch).toHaveBeenCalledWith("/api/v1/maintenance/backups", { method: "POST" });
});

it("keeps retention, worktree cleanup and history reset on the Maintenance tab, each confirmed", async () => {
  const user = userEvent.setup();
  let stale = [{ path: "/rig/run", branch: "bulletfarm/run-abc", run_id: "abc", unit_id: "" }];
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/health") return Response.json(fixture());
    if (init?.method === "DELETE") {
      if (url.endsWith("/stale-worktrees")) stale = [];
      return new Response(null, { status: 204 });
    }
    return okWorktrees(stale);
  });
  vi.stubGlobal("fetch", fetch);
  render(<Health tab="maintenance" />);
  expect(await screen.findByText("/rig/run")).toBeVisible();
  expect(await screen.findByText("Hourly storage samples are retained for 30 days.")).toBeVisible();

  await user.click(screen.getByRole("button", { name: "Reset derived history" }));
  const reset = await screen.findByRole("dialog");
  expect(fetch.mock.calls.some(([, init]) => init?.method === "DELETE")).toBe(false);
  await user.click(within(reset).getByRole("button", { name: "Cancel" }));
  expect(screen.queryByRole("dialog")).toBeNull();

  await user.click(screen.getByRole("button", { name: "Reset derived history" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Reset history" }));
  expect(await screen.findByText(/Derived history reset/)).toBeVisible();
  expect(fetch).toHaveBeenCalledWith("/api/v1/maintenance/history", { method: "DELETE" });

  await user.click(screen.getByRole("button", { name: "Clean stale worktrees" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Clean worktrees" }));
  expect(await screen.findByText("No stale worktrees in this rig.")).toBeVisible();
  expect(fetch).toHaveBeenCalledWith("/api/v1/maintenance/stale-worktrees", { method: "DELETE" });
  expect(screen.getByText("Stale worktrees cleaned.")).toBeVisible();
});

it("marks the worktrees cleanup keeps and says why cleanup kept one", async () => {
  const user = userEvent.setup();
  const reason = "the tip of bulletfarm/run-abc has no recorded remote copy; publish or archive your work before cleanup";
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/health") return Response.json(fixture());
    if (init?.method === "DELETE") return Response.json({ error: "worktrees_kept",
      message: `Cleanup kept a worktree: ${reason}.`, detail: `gc bulletfarm worktree clean-stale: exit status 1\nbulletfarm: worktree: ${reason}` }, { status: 409 });
    return Response.json({ worktrees: [
      { path: "/rig/run", branch: "bulletfarm/run-abc", run_id: "abc", unit_id: "", kept_reason: reason },
      { path: "/rig/units/api", branch: "bulletfarm/unit-abc/api", run_id: "abc", unit_id: "api" },
    ] });
  });
  vi.stubGlobal("fetch", fetch);
  render(<Health tab="maintenance" />);
  expect(await screen.findByText(`Kept: ${reason}`)).toBeVisible();
  expect(screen.getByText("Removes it")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Clean stale worktrees" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", { name: "Clean worktrees" }));
  expect(await within(screen.getByRole("dialog")).findByText(`Cleanup kept a worktree: ${reason}.`)).toBeVisible();
  expect(screen.queryByText("Gas City did not complete the request.")).toBeNull();
});

it("names degraded database statistics and unavailable artifact reads", async () => {
  const health = fixture();
  health.status = "degraded";
  health.storage.status = "degraded";
  health.storage.database.status = "degraded";
  health.storage.database.objectsStatus = "unavailable";
  health.storage.database.objectsDetail = "dbstat is not compiled into this SQLite driver";
  health.storage.database.objects = [];
  health.storage.artifacts.status = "degraded";
  const sessions = health.storage.artifacts.groups.find(group => group.id === "sessions");
  if (!sessions) throw new Error("session fixture missing");
  sessions.status = "unavailable";
  sessions.detail = "session artifact permission denied";
  const backups = health.storage.artifacts.groups.find(group => group.id === "backups");
  if (!backups) throw new Error("backup fixture missing");
  backups.status = "unavailable";
  backups.detail = "backup directory permission denied";
  health.storage.maintenance.backupCount = 0;
  health.storage.maintenance.backupsBytes = 0;
  health.storage.maintenance.lastBackupAt = undefined;
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/health" ? Response.json(health)
    : url === "/api/v1/readiness" ? Response.json(notRun()) : okWorktrees([])));
  const view = render(<Health tab="storage" />);
  expect(await screen.findByText("dbstat is not compiled into this SQLite driver")).toBeVisible();
  expect(screen.getByText(/session artifact permission denied/)).toBeVisible();
  expect(screen.queryByText(/0 files · 0 B/)).toBeNull();
  expect(screen.getAllByText("Degraded").length).toBeGreaterThan(0);
  expect(screen.getByRole("region", { name: "Runtime, session, service log and backup artifact storage" })).toBeVisible();
  view.rerender(<Health tab="maintenance" />);
  expect(await screen.findAllByText("Unavailable")).toHaveLength(2);
  view.rerender(<Health tab="readiness" />);
  const table = await screen.findByRole("table", { name: "Readiness checks" });
  expect(within(table).getByText("Storage read")).toBeVisible();
  expect(screen.getByText(/1 check needs attention/)).toBeVisible();
  expect(screen.getByRole("tab", { name: "Readiness 1" })).toBeVisible();
});

it("reports Gas City reads failing even when gc answers its version", async () => {
  const health = fixture();
  health.status = "degraded";
  health.city = { ok: false, detail: "Gas City could not be read: gc bd list: exit status 1: gc: controller unreachable" };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/health" ? Response.json(health)
    : url === "/api/v1/readiness" ? Response.json(notRun()) : okWorktrees([])));
  render(<Health tab="readiness" />);
  const table = await screen.findByRole("table", { name: "Readiness checks" });
  const row = within(table).getByText("Gas City reads").closest("tr");
  if (!row) throw new Error("no Gas City reads row");
  expect(within(row).getByText(/controller unreachable/)).toBeVisible();
  expect(within(row).getByText(/Start the city with gc start/)).toBeVisible();
  expect(within(row).queryByText("OK")).toBeNull();
  expect(screen.getByText(/1 check needs attention/)).toBeVisible();
  expect(screen.getAllByText("Degraded").length).toBeGreaterThan(0);
});

it("says the city is stopped, what that stops and how to start it, even while every read answers", async () => {
  const health = fixture();
  health.status = "degraded";
  health.halted = { haltedBy: "city_stopped", message: "The city is stopped: its controller is not running, so no agent works and no automation runs.",
    resume: "gc start /home/dev/cities/demo" };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/health" ? Response.json(health)
    : url === "/api/v1/readiness" ? Response.json(notRun()) : okWorktrees([])));
  render(<Health tab="readiness" />);
  const mentions = await screen.findAllByText(/The city is stopped: its controller is not running/);
  const banner = mentions.map(text => text.closest("[role=alert]")).find(Boolean) as HTMLElement;
  expect(banner).toHaveTextContent("do not advance until it resumes");
  expect(within(banner).getByText("gc start /home/dev/cities/demo", { exact: false })).toBeInTheDocument();
  const table = screen.getByRole("table", { name: "Readiness checks" });
  const row = within(table).getByText("City and rig running").closest("tr") as HTMLElement;
  expect(within(row).getByText("Run gc start /home/dev/cities/demo")).toBeVisible();
  expect(screen.getAllByText("Degraded").length).toBeGreaterThan(0);
  expect(screen.getByRole("tab", { name: /Readiness/ })).toHaveTextContent("1");
});

it("reflects the last doctor and preflight run in the header state, not only on Readiness", async () => {
  const health = fixture();
  health.status = "degraded";
  health.readiness = { ready: false, checkedAt: "2026-01-01T01:00:00Z", summary: "Doctor: 1 check failed; Preflight: 2 checks failed." };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/health" ? Response.json(health) : okWorktrees([])));
  render(<Health tab="storage" />);
  const banner = (await screen.findByText(/The last doctor and preflight run did not pass/)).closest("[role=alert]") as HTMLElement;
  expect(banner).toHaveTextContent("Doctor: 1 check failed; Preflight: 2 checks failed.");
  expect(within(banner).getByRole("link", { name: "Open Readiness" })).toHaveAttribute("href", "#/health/readiness");
  const header = screen.getByRole("heading", { level: 1, name: "Health" }).parentElement as HTMLElement;
  expect(header).toHaveTextContent("Degraded");
  expect(header).not.toHaveTextContent(/\bOK\b/);
  expect(screen.getByRole("tab", { name: /Readiness/ })).toHaveTextContent("1");
});

it("keeps the backup available and shows the detail when the first Health read fails", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    if (url === "/api/v1/health") return Response.json({ error: "internal", message: "Storage reader stopped.", detail: "sqlite: disk I/O error" }, { status: 503 });
    if (url.endsWith("/backups")) return Response.json({ filename: "offline-snapshot.db" });
    return okWorktrees([]);
  }));
  render(<Health tab="storage" />);
  const alert = await screen.findByRole("alert");
  expect(alert).toHaveTextContent("Storage reader stopped. Backup and cleanup stay available.");
  await user.click(within(alert).getByText("Technical details"));
  expect(within(alert).getByText("sqlite: disk I/O error")).toBeVisible();
  expect(screen.getByText(/^Offline/)).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Back up database" }));
  expect(await screen.findByText("Backup saved: offline-snapshot.db.")).toBeVisible();
});

it("keeps the last read on screen and turns Stale when a refresh fails", async () => {
  const user = userEvent.setup();
  let fail = false;
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    if (url === "/api/v1/health") {
      return fail ? Response.json({ message: "temporary read failure" }, { status: 500 }) : Response.json(fixture());
    }
    return okWorktrees([]);
  }));
  render(<Health tab="storage" />);
  expect((await screen.findAllByText("4.0 KiB")).length).toBeGreaterThan(0);
  fail = true;
  await user.click(screen.getByRole("button", { name: "Refresh now" }));
  expect(await screen.findByText(/^Stale since/)).toBeVisible();
  expect(screen.getAllByText("4.0 KiB").length).toBeGreaterThan(0);
  expect(screen.queryByRole("alert")).toBeNull();
});

it("announces the initial loading state", () => {
  vi.stubGlobal("fetch", vi.fn(() => new Promise<Response>(() => {})));
  render(<Health tab="storage" />);
  expect(screen.getByText("Loading service and storage health")).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: "Refresh now" })).toBeNull();
});

it("runs doctor and preflight on demand, shows progress and toasts the outcome", async () => {
  const user = userEvent.setup();
  let readiness = notRun();
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/health") return Response.json(fixture());
    if (url === "/api/v1/readiness" && init?.method === "POST") {
      readiness = { ...readiness, running: true, startedAt: new Date().toISOString(),
        sources: readiness.sources.map(source => ({ ...source, state: "running" as const })) };
      return Response.json(readiness, { status: 202 });
    }
    if (url === "/api/v1/readiness") return Response.json(readiness);
    return okWorktrees([]);
  });
  vi.stubGlobal("fetch", fetch);
  render(<Health tab="readiness" />);
  expect(await screen.findByText(/Not run since the control center started/)).toBeVisible();
  expect(fetch.mock.calls.some(([, init]) => init?.method === "POST")).toBe(false);

  await user.click(screen.getByRole("button", { name: "Run checks" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/readiness", { method: "POST" });
  expect(await screen.findByText(/Running doctor and preflight: 0 of 2 finished/)).toBeVisible();
  expect(screen.getByRole("button", { name: /Running checks/ })).toBeDisabled();

  const checkedAt = new Date().toISOString();
  readiness = { running: false, ready: false, startedAt: readiness.startedAt, checkedAt, sources: [
    { id: "doctor", label: "Doctor", command: "bulletfarm doctor", state: "notReady", checkedAt, checks: [
      { name: "gc", ok: true, detail: "1.5.1", fix: "" },
      { name: "forge-auth", ok: false, detail: "github login unavailable", fix: "Run gh auth login" },
    ] },
    { id: "preflight", label: "Preflight", command: "gc bulletfarm preflight", state: "notReady", checkedAt, checks: [
      { name: "store-rig", ok: true, detail: "pinned and reachable", fix: "" },
      { name: "forge-push", ok: false, detail: "origin refused to authenticate a push as gates push",
        fix: "put GH_TOKEN=<token> in the city's forge env file (chmod 600)" },
    ] },
  ] };
  expect(await screen.findByText("2 checks failed: doctor forge-auth, preflight forge-push.", {}, { timeout: 4000 })).toBeVisible();
  const table = screen.getByRole("table", { name: "Doctor and preflight checks" });
  const auth = within(table).getByText("forge-auth").closest("tr");
  const push = within(table).getByText("forge-push").closest("tr");
  if (!auth || !push) throw new Error("check rows missing");
  expect(within(auth).getByText("Failed")).toBeVisible();
  expect(within(auth).getByText("Run gh auth login")).toBeVisible();
  expect(within(push).getByText("origin refused to authenticate a push as gates push")).toBeVisible();
  expect(within(push).getByText("put GH_TOKEN=<token> in the city's forge env file (chmod 600)")).toBeVisible();
  expect(within(table).queryByText("Stated in the message.")).toBeNull();
  const store = within(table).getByText("store-rig").closest("tr");
  expect(store).toHaveTextContent("Passed");
  expect(store).toHaveTextContent("—");
  expect(within(table).getByText("gc").closest("tr")).toHaveTextContent("Passed");
  // Failed checks first, so their fixes are seen before the passed ones.
  const order = within(table).getAllByRole("row").slice(1).map(row => within(row).getAllByRole("cell")[2]?.textContent);
  expect(order).toEqual(["Failed", "Failed", "Passed", "Passed"]);
  // Message and Suggested fix wrap, so the fix stays beside its message instead of off-screen.
  expect(within(push).getByText("origin refused to authenticate a push as gates push").closest("td")).toHaveAttribute("data-wrap", "true");
  expect(within(table).getByRole("columnheader", { name: "Suggested fix" })).toHaveAttribute("data-wrap", "true");
  expect(screen.getAllByText("Not ready")).toHaveLength(2);
  expect(screen.queryByText(/Running doctor and preflight/)).toBeNull();
  expect(screen.getByRole("button", { name: "Run checks" })).toBeEnabled();
});

it("says which verb could not run and keeps its output under technical details", async () => {
  const user = userEvent.setup();
  const checkedAt = "2026-01-01T01:00:00Z";
  const readiness: Readiness = { running: false, ready: false, startedAt: checkedAt, checkedAt, sources: [
    { id: "doctor", label: "Doctor", command: "bulletfarm doctor", state: "ready", checkedAt, checks: [{ name: "gc", ok: true, detail: "1.5.1", fix: "" }] },
    { id: "preflight", label: "Preflight", command: "gc bulletfarm preflight", state: "unavailable", checkedAt, checks: [],
      detail: "gc bulletfarm preflight: exit status 2\nbulletfarm: no city found" },
  ] };
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/health" ? Response.json(fixture())
    : url === "/api/v1/readiness" ? Response.json(readiness) : okWorktrees([])));
  render(<Health tab="readiness" />);
  const alert = await screen.findByRole("alert");
  expect(alert).toHaveTextContent("Preflight could not run.");
  await user.click(within(alert).getByText("Technical details"));
  expect(within(alert).getByText(/no city found/)).toBeVisible();
  expect(screen.getByText("Could not run")).toBeVisible();
  expect(screen.getByText("Ready")).toBeVisible();
});

it("toasts a refused start", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/health") return Response.json(fixture());
    if (url === "/api/v1/readiness" && init?.method === "POST") return Response.json({ error: "internal", message: "Readiness checks are unavailable." }, { status: 500 });
    if (url === "/api/v1/readiness") return Response.json(notRun());
    return okWorktrees([]);
  }));
  render(<Health tab="readiness" />);
  await user.click(await screen.findByRole("button", { name: "Run checks" }));
  expect(await screen.findByText("Readiness checks are unavailable.")).toBeVisible();
});
