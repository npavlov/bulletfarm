import {render, screen} from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import {afterEach, expect, it, vi} from "vitest";
import {GateActions} from "./GateActions";
afterEach(() => vi.unstubAllGlobals());

it("retries the exact pending attempt without a destructive confirmation", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({outcome:"pass"}));
  vi.stubGlobal("fetch", fetch);
  const changed = vi.fn();
  render(<GateActions run="demo-1" gate={{id:"rec",controlId:"iteration-2",step:"solo",attempt:2,status:"pending"}} onChange={changed} />);
  await user.click(screen.getByRole("button",{name:"Retry solo · attempt 2"}));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/gates/iteration-2/retry", {method:"POST"});
  expect(screen.queryByRole("dialog")).toBeNull();
  expect(changed).toHaveBeenCalledOnce();
});

it("submits the exact attempt and requires a reason for skipping it", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async () => Response.json({outcome:"skipped"}));
  vi.stubGlobal("fetch", fetch);
  const changed = vi.fn();
  render(<GateActions run="demo-1" gate={{id:"rec",controlId:"iteration-2",step:"solo",attempt:2,status:"pending"}} onChange={changed} />);
  await user.click(screen.getByRole("button",{name:/Skip solo/}));
  await user.click(screen.getByRole("button",{name:"Record skip"}));
  expect(fetch).not.toHaveBeenCalled();
  await user.type(screen.getByRole("textbox",{name:"Reason for skipping"}),"Fixture unavailable");
  await user.click(screen.getByRole("button",{name:"Record skip"}));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/gates/iteration-2/skip", expect.objectContaining({method:"POST",body:JSON.stringify({reason:"Fixture unavailable"})}));
  expect(changed).toHaveBeenCalledOnce();
});
