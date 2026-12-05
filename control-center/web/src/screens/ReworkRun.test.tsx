import {render, screen} from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import {afterEach, expect, it, vi} from "vitest";
import {ReworkRun} from "./ReworkRun";

afterEach(() => vi.unstubAllGlobals());

it("sends the operator's feedback and selected units on request", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({phase:"implementing"}));
  vi.stubGlobal("fetch",fetch);
  const started = vi.fn();
  render(<ReworkRun run="demo-1" full onStarted={started}/>);
  expect(screen.getByRole("button",{name:"Reopen run"})).toBeDisabled();
  await user.type(screen.getByRole("textbox",{name:/Feedback/}),"Address the empty result.");
  await user.type(screen.getByRole("textbox",{name:/Design units/}),"encoder{enter}");
  await user.click(screen.getByRole("button",{name:"Reopen run"}));
  expect(fetch).not.toHaveBeenCalled();
  await user.click(screen.getByRole("button",{name:"Confirm rework"}));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/rework", expect.objectContaining({
    method:"POST",body:JSON.stringify({note:"Address the empty result.",units:["encoder"]}),
  }));
  expect(started).toHaveBeenCalledOnce();
});
