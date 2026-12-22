// @vitest-environment-options {"url":"http://192.0.2.20:7788/"}
import { screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { AgentSession } from "./Agents";

afterEach(() => vi.unstubAllGlobals());

it("lets a paired viewer inspect an active session while keeping terminal launch on the host", async () => {
  const request = vi.fn<(url: string) => Promise<Response>>(async () => Response.json({
    id:"s1", name:"Worker 1", role:"backend", rig:"demo", state:"active", template:"demo/bulletfarm.backend",
  }));
  vi.stubGlobal("fetch", request);
  render(<AgentSession id="s1"/>);
  expect(await screen.findByRole("button",{name:"Stop session"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Open local session"})).not.toBeInTheDocument();
  expect(screen.getByText(/watch the agent's console. It is never served to another device/)).toBeInTheDocument();
  expect(request.mock.calls.map(([url]) => url)).toEqual(["/api/v1/agents/s1"]);
});
