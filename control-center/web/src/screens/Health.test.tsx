import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import type { operations } from "../api/schema";
import { Health } from "./Health";

type HealthRead = operations["getHealth"]["responses"][200]["content"]["application/json"];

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
    gc: { ok: true, version: "1.5.1" }, store: { ok: true },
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

it("shows measured storage and preserves confirmed backup, reset and cleanup actions", async () => {
  const user = userEvent.setup();
  let stale = [{ path: "/rig/run", branch: "bulletfarm/run-abc", run_id: "abc", unit_id: "" }];
  const fetch = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/health") return Response.json(fixture());
    if (url.endsWith("/backups")) return Response.json({ filename: "snapshot.db" });
    if (init?.method === "DELETE") {
      if (url.endsWith("/stale-worktrees")) stale = [];
      return new Response(null, { status: 204 });
    }
    return okWorktrees(stale);
  });
  vi.stubGlobal("fetch", fetch);
  render(<Health />);
  expect(await screen.findByText("/rig/run")).toBeVisible();
  expect(screen.getByText("4.0 KiB")).toBeVisible();
  expect(screen.getByText("token_usage_run")).toBeVisible();
  expect(screen.getByText("Runtime artifacts")).toBeVisible();
  expect(screen.getByText("Hourly storage samples are retained for 30 days.")).toBeVisible();

  await user.click(screen.getByRole("button", { name: "Back up database" }));
  expect(await screen.findByText(/Saved snapshot.db/)).toBeVisible();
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
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/api/v1/health" ? Response.json(health) : okWorktrees([])));
  render(<Health />);
  expect(await screen.findByText("dbstat is not compiled into this SQLite driver")).toBeVisible();
  expect(screen.getByText(/session artifact permission denied/)).toBeVisible();
  expect(screen.getAllByText("Unavailable")).toHaveLength(2);
  expect(screen.queryByText(/0 files · 0 B/)).toBeNull();
  expect(screen.getAllByText("degraded").length).toBeGreaterThan(0);
  expect(screen.getByRole("region", { name: "Runtime, session, service log and backup artifact storage" })).toBeVisible();
});

it("keeps safe actions available when the first Health read fails", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    if (url === "/api/v1/health") return Response.json({ message: "storage reader stopped" }, { status: 503 });
    if (url.endsWith("/backups")) return Response.json({ filename: "offline-snapshot.db" });
    return okWorktrees([]);
  }));
  render(<Health />);
  expect(await screen.findByText(/Health data is unavailable: storage reader stopped/)).toBeVisible();
  expect(screen.getByText("No successful storage read is available. Retry Health to reconnect.")).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Back up database" }));
  expect(await screen.findByText(/Saved offline-snapshot.db/)).toBeVisible();
});

it("labels a failed refresh as the last successful read", async () => {
  const user = userEvent.setup();
  let fail = false;
  vi.stubGlobal("fetch", vi.fn(async (url: string) => {
    if (url === "/api/v1/health") {
      return fail ? Response.json({ message: "temporary read failure" }, { status: 500 }) : Response.json(fixture());
    }
    return okWorktrees([]);
  }));
  render(<Health />);
  expect(await screen.findByText("4.0 KiB")).toBeVisible();
  fail = true;
  await user.click(screen.getByRole("button", { name: "Refresh health" }));
  expect(await screen.findByText(/Showing the last successful read/)).toBeVisible();
  expect(screen.getByText("4.0 KiB")).toBeVisible();
});

it("announces the initial loading state", () => {
  vi.stubGlobal("fetch", vi.fn(() => new Promise<Response>(() => {})));
  render(<Health />);
  expect(screen.getByText("Loading service and storage health")).toBeVisible();
  expect(screen.getByRole("button", { name: "Refresh health" })).toHaveAttribute("aria-busy", "true");
});
