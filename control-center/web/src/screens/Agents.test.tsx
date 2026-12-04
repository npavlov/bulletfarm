import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { AgentSession, Agents } from "./Agents";

const backend = {
  id: "worker/17", name: "Worker 17", template: "demo/bulletfarm.backend", role: "backend",
  state: "active", rig: "demo", provider: "claude", runId: "spec-2", unitId: "api",
  beadId: "step-4", workDir: "/tmp/example/units/api",
};
afterEach(() => vi.unstubAllGlobals());

it("lists the rig's sessions, links to a specific session and filters by native state", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async (url: string) => Response.json({agents: url.endsWith("?state=active")
    ? [backend] : [{...backend, id: "worker-8", name: "Worker 8", state: "asleep", runId: "", unitId: ""}]}));
  vi.stubGlobal("fetch", request);
  render(<Agents />);
  expect(await screen.findByRole("link", {name:"Worker 17"})).toHaveAttribute("href", "#/agents/worker%2F17");
  expect(screen.getByRole("link", { name: "spec-2" })).toHaveAttribute("href", "#/features/spec-2");
  expect(screen.queryByRole("link", { name: "Worker 8" })).toBeNull();
  await user.selectOptions(screen.getByRole("combobox", { name: "Session state" }), "asleep");
  expect(await screen.findByRole("link", { name: "Worker 8" })).toBeInTheDocument();
  expect(screen.queryByRole("link", { name: "Worker 17" })).not.toBeInTheDocument();
  expect(request.mock.calls.map(([url]) => url)).toEqual(["/api/v1/agents?state=active", "/api/v1/agents?state=asleep"]);
});

it("opens the host terminal for the chosen session and stops only after confirmation", async () => {
  let state = "active";
  const request = vi.fn(async (path: string, options?: RequestInit) => {
    if (path.endsWith("/terminal")) return new Response(null, {status:204});
    if (path.endsWith("/stop") && options?.method === "POST") {
      state = "suspended";
      return Response.json({id:backend.id, state});
    }
    return Response.json({...backend, state});
  });
  vi.stubGlobal("fetch", request);
  const user = userEvent.setup();
  render(<AgentSession id={backend.id} />);
  expect(await screen.findByText(backend.workDir)).toBeInTheDocument();
  await user.click(screen.getByRole("button", { name: "Open local session" }));
  expect(request).toHaveBeenCalledWith("/api/v1/agents/worker%2F17/terminal", {method:"POST"});
  await user.click(screen.getByRole("button", { name: "Stop session" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", {name:"Cancel"}));
  expect(request.mock.calls.some(([url]) => url.endsWith("/stop"))).toBe(false);
  await user.click(screen.getByRole("button", { name: "Stop session" }));
  await user.click(within(screen.getByRole("dialog")).getByRole("button", {name:"Stop session"}));
  expect(request).toHaveBeenCalledWith("/api/v1/agents/worker%2F17/stop", {method:"POST"});
  expect(await screen.findByText("suspended")).toBeInTheDocument();
  expect(screen.queryByRole("button", {name:"Stop session"})).not.toBeInTheDocument();
});

it("preserves a failed stop and displays the server diagnostic", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url.endsWith("/stop")
    ? Response.json({message:"This session changed."}, {status:409}) : Response.json(backend)));
  render(<AgentSession id={backend.id}/>);
  await user.click(await screen.findByRole("button", {name:"Stop session"}));
  await user.click(within(screen.getByRole("dialog")).getByRole("button",{name:"Stop session"}));
  expect(await screen.findByText("This session changed.")).toBeInTheDocument();
  expect(screen.getByRole("button", {name:"Stop session"})).toBeEnabled();
});

it("shows an empty list and can refresh an unavailable agent service", async () => {
  const request = vi.fn().mockResolvedValueOnce(Response.json({message:"Agent service unavailable."}, {status:502}))
    .mockResolvedValueOnce(Response.json({agents:[]}));
  vi.stubGlobal("fetch", request);
  render(<Agents />);
  expect(await screen.findByText("Agent service unavailable.")).toBeInTheDocument();
  await userEvent.click(screen.getByRole("button", {name:"Refresh"}));
  expect(await screen.findByText("No agents running.")).toBeInTheDocument();
});
