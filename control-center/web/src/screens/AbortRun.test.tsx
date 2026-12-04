import {render, screen} from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import {afterEach, expect, it, vi} from "vitest";
import {AbortRun} from "./AbortRun";

afterEach(() => vi.unstubAllGlobals());

it("requires confirmation and shows retained worktrees after the run leaves the active list", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({runId:"demo-1",track:"pipeline",stoppedSessions:[],retainedWorktrees:["/trees/unit-a"]}));
  vi.stubGlobal("fetch", fetch);
  const onAborted = vi.fn();
  const {rerender} = render(<AbortRun id="demo-1" onAborted={onAborted} />);
  await user.click(screen.getByRole("button", {name:"Abort demo-1"}));
  expect(fetch).not.toHaveBeenCalled();
  await user.click(screen.getByRole("button", {name:"Abort run"}));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/abort", {method:"POST"});
  expect(onAborted).toHaveBeenCalledOnce();
  rerender(<AbortRun id="demo-1" enabled={false} />);
  expect(screen.getByText(/Retained worktrees: \/trees\/unit-a/)).toBeVisible();
});
