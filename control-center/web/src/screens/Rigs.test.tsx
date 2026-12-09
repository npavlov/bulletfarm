import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { Settings } from "./Settings";

afterEach(() => {
  window.history.replaceState(null, "", "/");
  vi.unstubAllGlobals();
});

const context = {
  cityName: "north", cityPath: "/srv/cities/north", rig: "widgets", rigSelection: "sole",
  changeRig: "The control center serves one rig, chosen when it starts. To serve another, run bulletfarm-cc service install -city /srv/cities/north -rig NAME (or start it with -rig NAME).",
};
const widgets = { name: "widgets", path: "/srv/src/widgets", defaultBranch: "main", prefix: "wid", suspended: false, served: true };
const gadgets = { name: "gadgets", path: "/srv/src/gadgets", suspended: true, served: false };

function stubRigs(rigs: object[], onWrite?: (url: string, init: RequestInit) => Response) {
  let current = rigs;
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (init?.method && init.method !== "GET") {
      const response = onWrite?.(url, init) ?? new Response(null, { status: 204 });
      if (response.ok && init.method === "DELETE") current = current.filter(rig => !url.endsWith("/" + (rig as { name: string }).name));
      return response;
    }
    if (url === "/api/v1/context") return Response.json(context);
    return Response.json({ cityName: "north", cityPath: "/srv/cities/north", rigs: current });
  });
  vi.stubGlobal("fetch", request);
  return request;
}

it("lists the city's rigs, marks the served one and says the panel serves one rig", async () => {
  stubRigs([widgets, gadgets]);
  render(<Settings tab="rigs" />);
  const table = await screen.findByRole("table", { name: "Rigs" });
  const served = within(table).getByText("widgets").closest("tr") as HTMLElement;
  expect(within(served).getByText("Served here")).toBeVisible();
  expect(within(served).getByText("/srv/src/widgets")).toBeVisible();
  const suspended = within(table).getByText("gadgets").closest("tr") as HTMLElement;
  expect(within(suspended).getByText("Suspended")).toBeVisible();
  expect(within(suspended).getByText("Not recorded")).toBeVisible();
  const note = await screen.findByText(/The panel serves widgets, the city's only project rig/);
  expect(note).toHaveTextContent("bulletfarm-cc service install -city /srv/cities/north -rig NAME");
});

it("adds a rig with the CLI's non-interactive inputs, sending only what was entered", async () => {
  const user = userEvent.setup();
  const writes: unknown[] = [];
  stubRigs([widgets], (_url, init) => {
    writes.push(JSON.parse(String(init.body)));
    return Response.json({ name: "gadgets", output: "Rig:            gadgets (/srv/src/gadgets)" }, { status: 201 });
  });
  render(<Settings tab="rigs" />);
  await screen.findByRole("table", { name: "Rigs" });
  await user.click(screen.getByRole("button", { name: "Add rig" }));
  const dialog = await screen.findByRole("dialog", { name: "Add rig" });
  expect(dialog).toHaveTextContent("spends tokens");
  const bind = within(dialog).getByRole("button", { name: "Bind repository" });
  expect(bind).toBeDisabled();
  await user.type(within(dialog).getByLabelText(/Repository directory/), "src/gadgets");
  expect(within(dialog).getByText("Use an absolute path or one under ~/.")).toBeVisible();
  await user.clear(within(dialog).getByLabelText(/Repository directory/));
  await user.type(within(dialog).getByLabelText(/Repository directory/), "~/src/gadgets");
  await user.type(within(dialog).getByLabelText(/Rig name/), "gadgets");
  await user.click(within(dialog).getByText("Branch, worktrees and forge"));
  await user.click(within(dialog).getByRole("radio", { name: "GitLab" }));
  await user.click(within(dialog).getByRole("radio", { name: "Automatic" }));
  await user.click(bind);
  await waitFor(() => expect(screen.queryByRole("dialog", { name: "Add rig" })).toBeNull());
  expect(writes).toEqual([{ path: "~/src/gadgets", name: "gadgets", forge: "gitlab", runMode: "automatic" }]);
  expect(await screen.findByText("Added rig gadgets.")).toBeVisible();
});

it("keeps the add dialog open with the setup's refusal", async () => {
  const user = userEvent.setup();
  stubRigs([widgets], () => Response.json({
    error: "invalid_rig", message: "Could not add the rig: cannot read github repository example/private on github.com.",
    detail: "gc bulletfarm rig add: exit status 1",
  }, { status: 400 }));
  render(<Settings tab="rigs" />);
  await screen.findByRole("table", { name: "Rigs" });
  await user.click(screen.getByRole("button", { name: "Add rig" }));
  const dialog = await screen.findByRole("dialog", { name: "Add rig" });
  await user.type(within(dialog).getByLabelText(/Repository directory/), "/srv/src/private");
  await user.click(within(dialog).getByRole("button", { name: "Bind repository" }));
  expect(await within(dialog).findByText(/cannot read github repository example\/private/)).toBeVisible();
  expect(screen.getByRole("dialog", { name: "Add rig" })).toBeVisible();
});

it("removes a rig only after a confirmation that says what is removed and what stays", async () => {
  const user = userEvent.setup();
  const request = stubRigs([widgets, gadgets]);
  render(<Settings tab="rigs" />);
  const table = await screen.findByRole("table", { name: "Rigs" });
  const row = within(table).getByText("widgets").closest("tr") as HTMLElement;
  await user.click(within(row).getByRole("button", { name: "Remove…" }));
  const dialog = await screen.findByRole("dialog", { name: "Remove rig?" });
  expect(dialog).toHaveTextContent("Remove widgets from north?");
  expect(dialog).toHaveTextContent("its binding in the city and its settings");
  expect(dialog).toHaveTextContent("Kept on disk: the checkout at /srv/src/widgets, its bead store");
  expect(dialog).toHaveTextContent("The panel serves this rig");
  expect(request.mock.calls.some(([, init]) => init?.method === "DELETE")).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Remove rig" }));
  expect(request.mock.calls.some(([url, init]) => init?.method === "DELETE" && url === "/api/v1/rigs/widgets")).toBe(true);
  expect(await screen.findByText(/Removed rig widgets\./)).toBeVisible();
  await waitFor(() => expect(within(screen.getByRole("table", { name: "Rigs" })).queryByText("widgets")).toBeNull());
});
