import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import type { components } from "../api/schema";
import { expectNoA11yViolations } from "../test/a11y";
import { renderWithToasts as render } from "../test/render";
import { ProjectProfile } from "./ProjectProfile";

type Profile = components["schemas"]["ProjectProfile"];

afterEach(() => vi.unstubAllGlobals());

const draftDigest = "a".repeat(64);
const confirmedDigest = "b".repeat(64);
const commit = "c".repeat(40);

const parsed = {
  schema: 1,
  languages: ["Go"],
  surfaces: { service: ["service/**"] },
  commands: { build: "./scripts/build", test: "./scripts/check" },
};

function profile(overrides: Partial<Profile> = {}): Profile {
  return {
    state: "draft",
    source: "draft",
    profile: 'schema = 1\nlanguages = ["Go"]\n\n[surfaces]\nservice = ["service/**"]\n\n[commands]\nbuild = "./scripts/build"\ntest = "./scripts/check"\n',
    profile_sha256: draftDigest,
    parsed,
    invalid: null,
    verification: null,
    confirmed: { profile: "schema = 1\n# the old one\n", profile_sha256: confirmedDigest },
    rig_revision: commit,
    verification_run: null,
    discovery: null,
    ...overrides,
  };
}

const failedReport = {
  profile_sha256: draftDigest,
  revision: commit,
  passed: false,
  failure: "build left changes in the worktree: out/tool; test timed out",
  dirty: ["out/tool"],
  commands: [
    { name: "build", command: "./scripts/build", exit_code: 0, outcome: "passed", duration_ms: 1200, dirty: ["out/tool"] },
    { name: "test", command: "./scripts/check", exit_code: null, outcome: "timeout", duration_ms: 300000, dirty: [] },
  ],
};

const passedReport = {
  ...failedReport,
  passed: true,
  failure: null,
  dirty: [],
  commands: [
    { name: "build", command: "./scripts/build", exit_code: 0, outcome: "passed", duration_ms: 1200, dirty: [] },
    { name: "test", command: "./scripts/check", exit_code: 0, outcome: "passed", duration_ms: 800, dirty: [] },
  ],
};

it("shows the draft beside the confirmed profile, with each command's outcome, duration and left-over files", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(profile({
    verification: failedReport,
    verification_run: { running: false, profile_sha256: draftDigest, started_at: "2026-12-08T10:00:00Z", log: "profile verification: running build: ./scripts/build\n" },
  }))));
  const { container } = render(<ProjectProfile />);
  expect(await screen.findByText("Draft")).toBeVisible();
  expect(screen.getByText(`The confirmed profile ${confirmedDigest.slice(0, 12)}, not this draft`)).toBeVisible();
  expect(screen.getByRole("heading", { name: "Confirmed profile" })).toBeVisible();
  const commands = screen.getByRole("table", { name: "Profile commands" });
  expect(within(commands).getByText("./scripts/check")).toBeVisible();
  const results = screen.getByRole("table", { name: "Verification results" });
  const build = within(results).getByText("build").closest("tr") as HTMLElement;
  expect(within(build).getByText("Left changes")).toBeVisible();
  expect(within(build).getByText("out/tool")).toBeVisible();
  expect(within(build).getByText("1.2 s")).toBeVisible();
  const test = within(results).getByText("test").closest("tr") as HTMLElement;
  expect(within(test).getByText("Timed out")).toBeVisible();
  expect(within(test).getAllByText("None")).toHaveLength(2);
  expect(screen.getAllByText(/build left changes in the worktree: out\/tool/).length).toBeGreaterThan(0);
  expect(screen.getByRole("button", { name: "Approve…" })).toBeDisabled();
  expect(screen.getByText("profile verification: running build: ./scripts/build")).toBeInTheDocument();
  await expectNoA11yViolations(container);
});

it("starts verification, follows its log and says how it ended", async () => {
  const user = userEvent.setup();
  const running = profile({ verification_run: { running: true, profile_sha256: draftDigest, started_at: "2026-12-08T10:00:00Z", log: "profile verification: running build: ./scripts/build\n" } });
  const finished = profile({ verification: passedReport,
    verification_run: { running: false, profile_sha256: draftDigest, started_at: "2026-12-08T10:00:00Z", log: "profile verification: passed\n" } });
  // Before verification, once while it runs, then finished.
  const reads = [profile()];
  const request = vi.fn(async (url: string, init?: RequestInit) => {
    if (url === "/api/v1/profile/verify" && init?.method === "POST") {
      reads.push(running);
      return Response.json(running, { status: 202 });
    }
    return Response.json(reads.shift() ?? finished);
  });
  vi.stubGlobal("fetch", request);
  render(<ProjectProfile />);
  await user.click(await screen.findByRole("button", { name: "Verify" }));
  expect(await screen.findByText("Verification started.")).toBeVisible();
  expect(screen.getByRole("button", { name: "Verifying" })).toBeDisabled();
  expect(screen.getByText("profile verification: running build: ./scripts/build")).toBeInTheDocument();
  expect(await screen.findByText("Verification passed.", {}, { timeout: 4000 })).toBeVisible();
  expect(screen.getByRole("button", { name: "Approve…" })).toBeEnabled();
});

it("approves only after a confirmation that says which runs the change affects", async () => {
  const user = userEvent.setup();
  const request = vi.fn<(url: string, init?: RequestInit) => Promise<Response>>(async url => {
    if (url === "/api/v1/profile/approve") {
      return Response.json(profile({ state: "confirmed", source: "installed", verification: passedReport,
        confirmed: { profile: "x", profile_sha256: draftDigest } }));
    }
    return Response.json(profile({ verification: passedReport }));
  });
  vi.stubGlobal("fetch", request);
  render(<ProjectProfile />);
  expect(await screen.findByText(/Verification passed on the rig's current commit/)).toBeVisible();
  await user.click(screen.getByRole("button", { name: "Approve…" }));
  const dialog = await screen.findByRole("dialog", { name: "Approve project profile?" });
  expect(dialog).toHaveTextContent("Each feature run started on this rig from now on");
  expect(dialog).toHaveTextContent("Runs already in progress keep the profile they started with");
  expect(dialog).toHaveTextContent("2 commands, verified on commit " + commit.slice(0, 12));
  expect(request.mock.calls.some(([url]) => url === "/api/v1/profile/approve")).toBe(false);
  await user.click(within(dialog).getByRole("button", { name: "Approve profile" }));
  expect(await screen.findByText("Profile confirmed. Commit .bulletfarm/profile.toml in the rig.")).toBeVisible();
  const call = request.mock.calls.find(([url]) => url === "/api/v1/profile/approve");
  expect(JSON.parse(String(call?.[1]?.body))).toEqual({ sha256: draftDigest });
  expect(screen.getByText("Confirmed")).toBeVisible();
  expect(screen.getByText("This profile")).toBeVisible();
});

it("queues discovery only after saying it spends tokens", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async (url: string) => url === "/api/v1/profile/discover"
    ? Response.json(profile({ discovery: { bead_id: "wd-scout", routed: true, candidate: false }, message: "Queued setup scout wd-scout." }), { status: 202 })
    : Response.json(profile()));
  vi.stubGlobal("fetch", request);
  render(<ProjectProfile />);
  await user.click(await screen.findByRole("button", { name: "Discover again…" }));
  const dialog = await screen.findByRole("dialog", { name: "Discover the profile again?" });
  expect(dialog).toHaveTextContent("It spends tokens");
  expect(dialog).toHaveTextContent("Your saved draft stays on screen");
  await user.click(within(dialog).getByRole("button", { name: "Queue setup scout" }));
  expect(await screen.findByText("Queued setup scout wd-scout.")).toBeVisible();
  expect(screen.getByText("Queued as wd-scout")).toBeVisible();
});

it("saves a draft from the form or as TOML with the digest of the profile on screen", async () => {
  const user = userEvent.setup();
  const saved: { content: string; sha256: string }[] = [];
  const request = vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method === "PUT") {
      saved.push(JSON.parse(String(init.body)));
      return Response.json(profile({ message: "Saved draft." }));
    }
    return Response.json(profile());
  });
  vi.stubGlobal("fetch", request);
  render(<ProjectProfile />);
  await user.click(await screen.findByRole("button", { name: "Edit" }));
  let dialog = await screen.findByRole("dialog", { name: "Edit project profile" });
  const lint = within(dialog).getByRole("textbox", { name: "Command: lint" });
  await user.type(lint, "./scripts/inspect");
  await user.click(within(dialog).getByRole("button", { name: "Save draft" }));
  expect(await screen.findByText("Draft saved. Verify it before approving.")).toBeVisible();
  expect(saved[0]?.sha256).toBe(draftDigest);
  expect(saved[0]?.content).toContain('lint = "./scripts/inspect"');
  expect(saved[0]?.content).toContain('service = ["service/**"]');

  await user.click(screen.getByRole("button", { name: "Edit" }));
  dialog = await screen.findByRole("dialog", { name: "Edit project profile" });
  await user.click(within(dialog).getByRole("radio", { name: "TOML" }));
  const text = within(dialog).getByRole("textbox", { name: "profile.toml" });
  await user.clear(text);
  await user.type(text, "schema = 1");
  await user.click(within(dialog).getByRole("button", { name: "Save draft" }));
  await waitFor(() => expect(saved).toHaveLength(2));
  expect(saved[1]?.content).toBe("schema = 1");
});

it("keeps edits when switching between Form and TOML, and saves what is on screen", async () => {
  const user = userEvent.setup();
  const saved: string[] = [];
  vi.stubGlobal("fetch", vi.fn(async (_url: string, init?: RequestInit) => {
    if (init?.method === "PUT") saved.push(JSON.parse(String(init.body)).content);
    return Response.json(profile({ profile: "# kept while the form is untouched\n" + profile().profile }));
  }));
  render(<ProjectProfile />);
  await user.click(await screen.findByRole("button", { name: "Edit" }));
  const dialog = await screen.findByRole("dialog", { name: "Edit project profile" });

  // Untouched form: the TOML keeps the file as it was, comments included.
  await user.click(within(dialog).getByRole("radio", { name: "TOML" }));
  expect(within(dialog).getByRole("textbox", { name: "profile.toml" })).toHaveValue("# kept while the form is untouched\n" + profile().profile);
  await user.click(within(dialog).getByRole("radio", { name: "Form" }));

  // Form edits show in the TOML.
  await user.type(within(dialog).getByRole("textbox", { name: "Languages" }), "Markdown{Enter}");
  await user.type(within(dialog).getByRole("textbox", { name: "Command: install" }), "./scripts/fetch");
  await user.click(within(dialog).getByText("Local build: start, stop, ready check and address"));
  await user.type(within(dialog).getByRole("textbox", { name: "Command: start" }), "./scripts/start");
  await user.click(within(dialog).getByRole("radio", { name: "TOML" }));
  const text = within(dialog).getByRole("textbox", { name: "profile.toml" });
  expect((text as HTMLTextAreaElement).value).toContain('languages = ["Go", "Markdown"]');
  expect((text as HTMLTextAreaElement).value).toContain('[commands]\ninstall = "./scripts/fetch"\n');
  expect((text as HTMLTextAreaElement).value).toContain('start = "./scripts/start"');

  // TOML edits show in the form.
  await user.click(text);
  await user.keyboard("{Control>}{End}{/Control}");
  await user.paste('stop = "./scripts/stop"\n\n[environment]\nhealth = "./scripts/ready"\nurl = "http://127.0.0.1:{port}/"\n');
  await user.click(within(dialog).getByRole("radio", { name: "Form" }));
  expect(within(dialog).getByRole("textbox", { name: "Command: start" })).toHaveValue("./scripts/start");
  expect(within(dialog).getByRole("textbox", { name: "Command: stop" })).toHaveValue("./scripts/stop");
  expect(within(dialog).getByRole("textbox", { name: "Ready check" })).toHaveValue("./scripts/ready");
  expect(within(dialog).getByRole("textbox", { name: "Address" })).toHaveValue("http://127.0.0.1:{port}/");

  await user.click(within(dialog).getByRole("button", { name: "Save draft" }));
  await waitFor(() => expect(saved).toHaveLength(1));
  expect(saved[0]).toContain('languages = ["Go", "Markdown"]');
  expect(saved[0]).toContain('start = "./scripts/start"\nstop = "./scripts/stop"');
  expect(saved[0]).toContain('[environment]\nhealth = "./scripts/ready"\nurl = "http://127.0.0.1:{port}/"');
});

it("asks for every local build field once a ready check or address is given", async () => {
  const user = userEvent.setup();
  const request = vi.fn(async () => Response.json(profile()));
  vi.stubGlobal("fetch", request);
  render(<ProjectProfile />);
  await user.click(await screen.findByRole("button", { name: "Edit" }));
  const dialog = await screen.findByRole("dialog", { name: "Edit project profile" });
  await user.click(within(dialog).getByText("Local build: start, stop, ready check and address"));
  await user.type(within(dialog).getByRole("textbox", { name: "Ready check" }), "./scripts/ready");
  await user.click(within(dialog).getByRole("button", { name: "Save draft" }));
  expect(await within(dialog).findByText(/A local build needs a start command, a stop command/)).toBeVisible();
  expect(within(dialog).getByRole("textbox", { name: "Command: start" })).toHaveAccessibleDescription("A local build needs a start command.");
  expect(within(dialog).getByRole("textbox", { name: "Address" })).toHaveAccessibleDescription("A local build needs an address.");
  expect(request.mock.calls.some(call => ((call as unknown[])[1] as RequestInit | undefined)?.method === "PUT")).toBe(false);
});

it("keeps the editor open with the pack's reason when a draft is refused", async () => {
  const user = userEvent.setup();
  vi.stubGlobal("fetch", vi.fn(async (_url: string, init?: RequestInit) => init?.method === "PUT"
    ? Response.json({ error: "profile_rejected", message: "Invalid profile: line 2: unknown key foo." }, { status: 400 })
    : Response.json(profile({ profile: "schema = 1\nfoo = 1\n", parsed: null, invalid: "line 2: unknown key foo" }))));
  render(<ProjectProfile />);
  expect(await screen.findByText("The profile is invalid: line 2: unknown key foo. Edit it to fix it.")).toBeVisible();
  expect(screen.getByRole("button", { name: "Verify" })).toBeDisabled();
  await user.click(screen.getByRole("button", { name: "Edit" }));
  const dialog = await screen.findByRole("dialog", { name: "Edit project profile" });
  expect(within(dialog).getByRole("radio", { name: "Form" })).toBeDisabled();
  expect(within(dialog).getByText(/The form cannot show this text \(line 2: unknown key foo\)/)).toBeVisible();
  await user.click(within(dialog).getByRole("button", { name: "Save draft" }));
  expect(await within(dialog).findByText("Invalid profile: line 2: unknown key foo.")).toBeVisible();
});

it("warns of a command that names a path of this machine, and still lets the operator approve", async () => {
  const user = userEvent.setup();
  const path = "/Users/sam.doe/tools/widget-gen";
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(profile({
    parsed: { ...parsed, commands: { ...parsed.commands, test: `${path} --check` } }, verification: passedReport,
    local_paths: [{ name: "test", command: `${path} --check`, path }],
  }))));
  const { container } = render(<ProjectProfile />);
  const commands = await screen.findByRole("table", { name: "Profile commands" });
  expect(within(commands).getAllByText(`Path of this machine: ${path}`)).toHaveLength(1);
  expect(screen.getByText(/Some commands name a path of this machine/)).toBeVisible();
  await expectNoA11yViolations(container);
  await user.click(screen.getByRole("button", { name: "Approve…" }));
  const dialog = await screen.findByRole("dialog", { name: "Approve project profile?" });
  expect(dialog).toHaveTextContent(`test names ${path}, a path of this machine`);
  expect(within(dialog).getByRole("button", { name: "Approve profile" })).toBeEnabled();
});

it("shows what the scout says about its proposal, and nothing when it says nothing", async () => {
  const discovery = { bead_id: "wd-scout", routed: true, candidate: true };
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(profile({ source: "scout",
    discovery: { ...discovery, summary: "TESTS ALREADY FAIL on abc123: make test.\n\n137 test files skip without a database." } }))));
  const view = render(<ProjectProfile />);
  expect(await screen.findByText("TESTS ALREADY FAIL on abc123: make test.")).toBeVisible();
  expect(screen.getByText("137 test files skip without a database.")).toBeVisible();
  view.unmount();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(profile({ source: "scout", discovery }))));
  render(<ProjectProfile />);
  await screen.findByText("Proposal ready (wd-scout)");
  expect(screen.queryByText("What the scout says")).toBeNull();
});

it("names the CI commands the scout left out, and claims nothing when its receipt does not say", async () => {
  const discovery = { bead_id: "wd-scout", routed: true, candidate: true };
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(profile({ source: "scout",
    discovery: { ...discovery, left_out: [{ command: "make image-scan", source: ".github/workflows/ci.yml", reason: "Scans the published image" }] } }))));
  const view = render(<ProjectProfile />);
  const table = await screen.findByRole("table", { name: "Commands the scout left out" });
  expect(within(table).getByText("make image-scan")).toBeVisible();
  expect(within(table).getByText(".github/workflows/ci.yml")).toBeVisible();
  expect(within(table).getByText("Scans the published image")).toBeVisible();
  view.unmount();
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(profile({ source: "scout", discovery }))));
  render(<ProjectProfile />);
  await screen.findByText("Proposal ready (wd-scout)");
  expect(screen.queryByText("CI commands left out")).toBeNull();
});
