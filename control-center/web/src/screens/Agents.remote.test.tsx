// @vitest-environment-options {"url":"http://192.0.2.20:7788/"}
import { screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { AgentSession } from "./Agents";

afterEach(() => vi.unstubAllGlobals());

it("lets a paired viewer inspect an active session while keeping terminal launch on the host", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({
    id:"s1", name:"Worker 1", role:"backend", rig:"demo", state:"active", template:"demo/bulletfarm.backend",
  })));
  render(<AgentSession id="s1"/>);
  expect(await screen.findByRole("button",{name:"Stop session"})).toBeInTheDocument();
  expect(screen.queryByRole("button",{name:"Open local session"})).not.toBeInTheDocument();
});
