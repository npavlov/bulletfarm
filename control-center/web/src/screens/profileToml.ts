/*
 * The project profile as the form edits it, and back to profile.toml. The
 * pack validates every saved draft; this only writes what the form holds.
 * Saving from the form rewrites the file, so its comments are not kept.
 */
import type { components } from "../api/schema";

export type ParsedProfile = components["schemas"]["ParsedProfile"];

/** The operations a profile may name, in the order verification runs them. */
export const profileOperations = ["build", "test", "lint", "typecheck", "format", "start", "stop"] as const;
export type ProfileOperation = typeof profileOperations[number];

/** What each operation is for, as the form explains it. */
export const operationHints: Record<ProfileOperation, string> = {
  build: "Builds the project. Output must go to an ignored path.",
  test: "Runs the tests.",
  lint: "Checks style and common mistakes.",
  typecheck: "Checks types, when the language has a separate step.",
  format: "Checks formatting without rewriting files.",
  start: "Starts a local build that keeps running; it gets BF_ENV_HOST, BF_ENV_PORT and BF_ENV_DATA.",
  stop: "Stops the local build that start began.",
};

export interface ProfileForm {
  languages: string[];
  surfaces: Record<string, string[]>;
  commands: Partial<Record<ProfileOperation, string>>;
}

export function formOf(parsed: ParsedProfile): ProfileForm {
  const commands: ProfileForm["commands"] = {};
  for (const operation of profileOperations) {
    const command = parsed.commands[operation];
    if (command) commands[operation] = command;
  }
  return { languages: [...parsed.languages], surfaces: { ...parsed.surfaces }, commands };
}

const bareKey = /^[A-Za-z0-9_-]+$/;

/** A TOML basic string; JSON's escapes are a subset TOML accepts. */
function quoted(value: string): string {
  return JSON.stringify(value);
}

function key(name: string): string {
  return bareKey.test(name) ? name : quoted(name);
}

function list(values: readonly string[]): string {
  return "[" + values.map(quoted).join(", ") + "]";
}

/**
 * profile.toml for the form's languages, areas and commands. Per-area
 * commands and the local build environment come from the parsed profile
 * unchanged, because the form does not edit them.
 */
export function profileToml(form: ProfileForm, parsed: ParsedProfile): string {
  const lines = ["schema = 1", `languages = ${list(form.languages)}`, "", "[surfaces]"];
  for (const [name, paths] of Object.entries(form.surfaces)) lines.push(`${key(name)} = ${list(paths)}`);
  lines.push("", "[commands]");
  for (const operation of profileOperations) {
    const command = form.commands[operation]?.trim();
    if (command) lines.push(`${operation} = ${quoted(command)}`);
  }
  for (const [area, commands] of Object.entries(parsed.surface_commands ?? {})) {
    lines.push("", `[surface_commands.${key(area)}]`);
    for (const [operation, command] of Object.entries(commands)) lines.push(`${key(operation)} = ${quoted(command)}`);
  }
  const environment = parsed.environment;
  if (environment && (environment.health || environment.url)) {
    lines.push("", "[environment]");
    if (environment.health) lines.push(`health = ${quoted(environment.health)}`);
    if (environment.url) lines.push(`url = ${quoted(environment.url)}`);
  }
  return lines.join("\n") + "\n";
}

export interface ProfileCommandRow {
  id: string;
  /** The name a verification report uses: "test", "surface_commands.service.lint", "environment.health". */
  name: string;
  operation: string;
  /** "" for the whole project, else the area or "Local build". */
  scope: string;
  command: string;
}

/** Every command the profile declares, in a table's order: whole-project first, then per area, then the local build check. */
export function commandRows(parsed: ParsedProfile): ProfileCommandRow[] {
  const rows: ProfileCommandRow[] = [];
  for (const operation of profileOperations) {
    const command = parsed.commands[operation];
    if (command) rows.push({ id: operation, name: operation, operation, scope: "", command });
  }
  for (const [area, commands] of Object.entries(parsed.surface_commands ?? {})) {
    for (const [operation, command] of Object.entries(commands)) {
      const name = `surface_commands.${area}.${operation}`;
      rows.push({ id: name, name, operation, scope: area, command });
    }
  }
  if (parsed.environment?.health) {
    rows.push({ id: "environment.health", name: "environment.health", operation: "health", scope: "Local build", command: parsed.environment.health });
  }
  return rows;
}
