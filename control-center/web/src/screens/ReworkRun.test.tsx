import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts } from "../test/render";
import { ReworkDialog } from "./ReworkRun";

afterEach(() => vi.unstubAllGlobals());

const design = `# Export

\`\`\`bulletfarm-plan
{"schema":2,"units":[{"id":"encoder","title":"Encode rows","needs":[]},{"id":"download","title":"Download button","needs":["encoder"]}]}
\`\`\``;

it("sends the feedback and the units chosen from the design's plan", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async (url: string) => Response.json(url.endsWith("/design")
    ? { run_id: "demo-1", phase: "draft", design_path: "specs/export/design.md", plan_generation: 1, content: design }
    : { phase: "implementing" }));
  vi.stubGlobal("fetch", fetch);
  const started = vi.fn();
  const onClose = vi.fn();
  renderWithToasts(<ReworkDialog run="demo-1" title="Export records" full onClose={onClose} onStarted={started} />);
  const send = screen.getByRole("button", { name: "Send to rework" });
  expect(send).toBeDisabled();
  await user.type(screen.getByRole("textbox", { name: /Feedback/ }), "Address the empty result.");
  await user.click(await screen.findByRole("checkbox", { name: /Encode rows/ }));
  await user.click(send);
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/rework", expect.objectContaining({
    method: "POST", body: JSON.stringify({ note: "Address the empty result.", units: ["encoder"] }),
  }));
  expect(started).toHaveBeenCalledOnce();
  expect(onClose).toHaveBeenCalledOnce();
  expect(await screen.findByText("Export records returns to implementation with your feedback.")).toBeVisible();
});

it("waits for the design's units before it can be sent, so the unit choice is not skipped", async () => {
  const user = userEvent.setup();
  let answer: (response: Response) => void = () => {};
  vi.stubGlobal("fetch", vi.fn(() => new Promise<Response>(resolve => { answer = resolve; })));
  renderWithToasts(<ReworkDialog run="demo-1" full onClose={vi.fn()} onStarted={vi.fn()} />);
  await user.type(screen.getByRole("textbox", { name: /Feedback/ }), "Address the empty result.");
  expect(screen.getByText("Reading the design's units")).toBeVisible();
  expect(screen.getByRole("button", { name: "Send to rework" })).toBeDisabled();
  answer(Response.json({ run_id: "demo-1", phase: "draft", design_path: "specs/export/design.md", plan_generation: 1, content: design }));
  expect(await screen.findByRole("checkbox", { name: /Encode rows/ })).toBeVisible();
  expect(screen.getByRole("button", { name: "Send to rework" })).toBeEnabled();
});

it("falls back to typed unit ids when the plan cannot be read, and needs no units in direct flow", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({ message: "No design." }, { status: 404 })));
  const view = renderWithToasts(<ReworkDialog run="demo-1" full onClose={vi.fn()} onStarted={vi.fn()} />);
  expect(await screen.findByRole("textbox", { name: /Design units/ })).toBeVisible();
  view.unmount();
  renderWithToasts(<ReworkDialog run="demo-2" full={false} onClose={vi.fn()} onStarted={vi.fn()} />);
  await user.type(screen.getByRole("textbox", { name: /Feedback/ }), "x");
  expect(screen.queryByRole("textbox", { name: /Design units/ })).toBeNull();
  expect(screen.queryByRole("checkbox")).toBeNull();
});

it("gives a small change to one agent, without the design's units", async () => {
  const user = userEvent.setup();
  const fetch = vi.fn(async (url: string) => Response.json(url.endsWith("/design")
    ? { run_id: "demo-1", phase: "draft", design_path: "specs/export/design.md", plan_generation: 1, content: design }
    : { phase: "implementing" }));
  vi.stubGlobal("fetch", fetch);
  renderWithToasts(<ReworkDialog run="demo-1" full onClose={vi.fn()} onStarted={vi.fn()} />);
  await user.type(screen.getByRole("textbox", { name: /Feedback/ }), "Address the empty result.");
  await user.click(await screen.findByRole("checkbox", { name: /Encode rows/ }));
  await user.click(screen.getByRole("radio", { name: "One agent" }));
  expect(screen.queryByRole("checkbox", { name: /Encode rows/ })).toBeNull();
  expect(screen.getByText(/Choose the full round when/)).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Send to rework" }));
  expect(fetch).toHaveBeenCalledWith("/api/v1/runs/demo-1/rework", expect.objectContaining({
    method: "POST", body: JSON.stringify({ note: "Address the empty result.", light: true }),
  }));
});
