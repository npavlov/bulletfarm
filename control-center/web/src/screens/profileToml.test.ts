import { expect, it } from "vitest";
import {
  commandRows, confirmedEnvironment, formOf, profileToml, readProfileToml, sameProfile, type ParsedProfile,
} from "./profileToml";

const parsed: ParsedProfile = {
  schema: 1,
  languages: ["Go"],
  surfaces: { service: ["service/**"] },
  commands: { install: "./scripts/fetch --locked", test: "./scripts/check --all", build: "./scripts/build", start: './scripts/serve --port "$BF_ENV_PORT"', stop: "./scripts/stop" },
  surface_commands: { service: { test: "./scripts/check-service" } },
  environment: { health: './scripts/ready "$BF_ENV_URL"', url: "http://127.0.0.1:{port}/" },
};

it("writes the form back as profile.toml, keeping per-area commands and the local build", () => {
  const form = formOf(parsed);
  form.languages.push("Markdown");
  form.commands.lint = "./scripts/inspect";
  form.commands.build = "  ";
  expect(profileToml(form)).toBe([
    "schema = 1",
    'languages = ["Go", "Markdown"]',
    "",
    "[surfaces]",
    'service = ["service/**"]',
    "",
    "[commands]",
    'install = "./scripts/fetch --locked"',
    'test = "./scripts/check --all"',
    'lint = "./scripts/inspect"',
    'start = "./scripts/serve --port \\"$BF_ENV_PORT\\""',
    'stop = "./scripts/stop"',
    "",
    "[surface_commands.service]",
    'test = "./scripts/check-service"',
    "",
    "[environment]",
    'health = "./scripts/ready \\"$BF_ENV_URL\\""',
    'url = "http://127.0.0.1:{port}/"',
    "",
  ].join("\n"));
});

it("keeps final checks through the form and lists them with their prerequisites", () => {
  const withFinal: ParsedProfile = { ...parsed, final_checks: {
    integration: { command: "./scripts/integration", requires: ["./scripts/runtime-ready"], verifies: "Database migrations" },
    contract: { command: "./scripts/contract", advisory: true, reuse: true },
  } };
  const text = profileToml(formOf(withFinal));
  expect(text).toContain([
    "[final_checks.integration]",
    'command = "./scripts/integration"',
    'requires = ["./scripts/runtime-ready"]',
    'verifies = "Database migrations"',
    "",
    "[final_checks.contract]",
    'command = "./scripts/contract"',
    "advisory = true",
    "reuse = true",
  ].join("\n"));
  expect(readProfileToml(text)).toEqual({ parsed: withFinal });
  expect(commandRows(withFinal).filter(row => row.name.startsWith("final_checks.")).map(row => `${row.name}|${row.scope}`)).toEqual([
    "final_checks.integration|Final check · needs ./scripts/runtime-ready", "final_checks.contract|Final check, advisory, reused on the same files",
  ]);
  expect(readProfileToml("schema = 1\nlanguages = []\n[surfaces]\na = [\"**\"]\n[commands]\n[final_checks.x]\nverifies = \"y\"\n").error)
    .toBe("line 1: final_checks.x needs a command");
  expect(readProfileToml("schema = 1\nlanguages = []\n[surfaces]\na = [\"**\"]\n[commands]\n[final_checks.x]\ncommand = \"y\"\nadvisory = \"no\"\n").error)
    .toBe("line 8: advisory needs true or false");
});

it("lists commands in the order verification names them", () => {
  expect(commandRows(parsed).map(row => `${row.name}|${row.scope}`)).toEqual([
    "install|", "build|", "test|", "start|", "stop|", "surface_commands.service.test|service", "environment.health|Local build",
  ]);
});

it("reads profile.toml back into the same profile, so form and TOML views agree", () => {
  expect(readProfileToml(profileToml(formOf(parsed)))).toEqual({ parsed });
  const form = formOf(parsed);
  form.environment.url = "http://127.0.0.1:{port}/app";
  const reread = readProfileToml(profileToml(form)).parsed;
  if (!reread) throw new Error("expected the form's TOML to read back");
  expect(sameProfile(formOf(reread), form)).toBe(true);
  expect(sameProfile(formOf(reread), formOf(parsed))).toBe(false);
});

it("reads the subset the pack accepts: comments, literal strings, escapes and multiline arrays", () => {
  const text = String.raw`# Project profile
schema = 1   # version
languages = [
  'Go',
  "Markdown", # trailing comma next
]

[surfaces]
service = ['service/**', "docs/my notes/**"]

[commands]
test = './scripts/check "$BF_ENV_PORT"'
stop = "./scripts/stop\t--now"
`;
  expect(readProfileToml(text)).toEqual({ parsed: {
    schema: 1,
    languages: ["Go", "Markdown"],
    surfaces: { service: ["service/**", "docs/my notes/**"] },
    commands: { test: './scripts/check "$BF_ENV_PORT"', stop: "./scripts/stop\t--now" },
  } });
});

it.each([
  ['schema = 1\n[commands]\ndeploy = "./ship"', "line 3: unknown key deploy in [commands]"],
  ["schema = 1\n[hooks]", "line 2: unknown table [hooks]"],
  ['schema = 1\nlanguages = ["Go"', "line 2: array is never closed (missing ])"],
  ["schema = 1\n[commands]\ntest = ./run", "line 3: unsupported value ./run: strings need quotes"],
  ["languages = []", "line 1: missing schema = 1"],
  ["schema = 1\nschema = 1", "line 2: schema is set twice"],
])("refuses what it cannot show as a form: %j", (text, error) => {
  expect(readProfileToml(text)).toEqual({ error });
});

it("knows whether the confirmed profile can run a local build", () => {
  expect(confirmedEnvironment({ state: "confirmed", parsed, confirmed: { profile: "" } })).toEqual({ ready: true });
  const bare: ParsedProfile = { ...parsed, environment: undefined };
  expect(confirmedEnvironment({ state: "confirmed", parsed: bare, confirmed: { profile: "" } }))
    .toEqual({ ready: false, reason: "no-environment" });
  // A draft is on screen: the confirmed text decides.
  expect(confirmedEnvironment({ state: "draft", parsed, confirmed: { profile: profileToml(formOf(bare)) } }))
    .toEqual({ ready: false, reason: "no-environment" });
  expect(confirmedEnvironment({ state: "draft", parsed: bare, confirmed: { profile: profileToml(formOf(parsed)) } }))
    .toEqual({ ready: true });
  expect(confirmedEnvironment({ state: "draft", parsed, confirmed: null })).toEqual({ ready: false, reason: "unconfirmed" });
});
