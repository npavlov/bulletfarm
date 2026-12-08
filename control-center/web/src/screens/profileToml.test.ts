import { expect, it } from "vitest";
import { commandRows, formOf, profileToml, type ParsedProfile } from "./profileToml";

const parsed: ParsedProfile = {
  schema: 1,
  languages: ["Go"],
  surfaces: { service: ["service/**"] },
  commands: { test: "./scripts/check --all", build: "./scripts/build", start: './scripts/serve --port "$BF_ENV_PORT"', stop: "./scripts/stop" },
  surface_commands: { service: { test: "./scripts/check-service" } },
  environment: { health: './scripts/ready "$BF_ENV_URL"', url: "http://127.0.0.1:{port}/" },
};

it("writes the form back as profile.toml, keeping what the form does not edit", () => {
  const form = formOf(parsed);
  form.languages.push("Markdown");
  form.commands.lint = "./scripts/inspect";
  form.commands.build = "  ";
  expect(profileToml(form, parsed)).toBe([
    "schema = 1",
    'languages = ["Go", "Markdown"]',
    "",
    "[surfaces]",
    'service = ["service/**"]',
    "",
    "[commands]",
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

it("lists commands in the order verification names them", () => {
  expect(commandRows(parsed).map(row => `${row.name}|${row.scope}`)).toEqual([
    "build|", "test|", "start|", "stop|", "surface_commands.service.test|service", "environment.health|Local build",
  ]);
});
