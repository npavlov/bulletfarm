/*
 * The project profile as the form edits it, read from and written back to
 * profile.toml. The pack validates every saved draft; this reads the TOML
 * subset profiles use (docs/profile.md) so the editor can show the same
 * profile as a form or as text, and writes what the form holds. Writing from
 * the form rewrites the file, so its comments are not kept.
 */
import type { components } from "../api/schema";

export type ParsedProfile = components["schemas"]["ParsedProfile"];
export type ProfileFinalCheck = components["schemas"]["ProfileFinalCheck"];

/** The operations a profile may name, in the order verification runs them. */
export const profileOperations = ["install", "build", "test", "lint", "typecheck", "format", "start", "stop"] as const;
export type ProfileOperation = typeof profileOperations[number];

/** The operations that check the code; install prepares them, start and stop belong to the local build. */
export const checkOperations = ["build", "test", "lint", "typecheck", "format"] as const satisfies readonly ProfileOperation[];

/** What each operation is for, as the form explains it. */
export const operationHints: Record<ProfileOperation, string> = {
  install: "Installs the dependencies from the lockfile, once before the checks and before the local build.",
  build: "Builds the project. Output must go to an ignored path.",
  test: "Runs the tests.",
  lint: "Checks style and common mistakes.",
  typecheck: "Checks types, when the language has a separate step.",
  format: "Checks formatting without rewriting files.",
  start: "Starts the local build and keeps it running, on the address in BF_ENV_HOST and BF_ENV_PORT with its data under BF_ENV_DATA.",
  stop: "Stops the local build that start began and releases its resources.",
};

export interface ProfileForm {
  languages: string[];
  surfaces: Record<string, string[]>;
  commands: Partial<Record<ProfileOperation, string>>;
  /** Per-area checks: kept as they are, the form does not edit them. */
  surfaceCommands: Record<string, Record<string, string>>;
  /** The [environment] table: how to tell the local build is ready and where it serves. */
  environment: { health: string; url: string };
  /** Final checks ([final_checks.NAME]): kept as they are, the form does not edit them. */
  finalChecks: Record<string, ProfileFinalCheck>;
}

export function formOf(parsed: ParsedProfile): ProfileForm {
  const commands: ProfileForm["commands"] = {};
  for (const operation of profileOperations) {
    const command = parsed.commands[operation];
    if (command) commands[operation] = command;
  }
  const surfaceCommands: ProfileForm["surfaceCommands"] = {};
  for (const [area, scoped] of Object.entries(parsed.surface_commands ?? {})) surfaceCommands[area] = { ...scoped };
  return {
    languages: [...parsed.languages],
    surfaces: Object.fromEntries(Object.entries(parsed.surfaces).map(([area, paths]) => [area, [...paths]])),
    commands,
    surfaceCommands,
    environment: { health: parsed.environment?.health ?? "", url: parsed.environment?.url ?? "" },
    finalChecks: Object.fromEntries(Object.entries(parsed.final_checks ?? {}).map(([name, check]) =>
      [name, { ...check, ...(check.requires ? { requires: [...check.requires] } : {}) }])),
  };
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

/** profile.toml for everything the form holds. */
export function profileToml(form: ProfileForm): string {
  const lines = ["schema = 1", `languages = ${list(form.languages)}`, "", "[surfaces]"];
  for (const [name, paths] of Object.entries(form.surfaces)) lines.push(`${key(name)} = ${list(paths)}`);
  lines.push("", "[commands]");
  for (const operation of profileOperations) {
    const command = form.commands[operation]?.trim();
    if (command) lines.push(`${operation} = ${quoted(command)}`);
  }
  for (const [area, commands] of Object.entries(form.surfaceCommands)) {
    lines.push("", `[surface_commands.${key(area)}]`);
    for (const [operation, command] of Object.entries(commands)) lines.push(`${key(operation)} = ${quoted(command)}`);
  }
  const health = form.environment.health.trim();
  const url = form.environment.url.trim();
  if (health || url) {
    lines.push("", "[environment]");
    if (health) lines.push(`health = ${quoted(health)}`);
    if (url) lines.push(`url = ${quoted(url)}`);
  }
  for (const [name, check] of Object.entries(form.finalChecks)) {
    lines.push("", `[final_checks.${key(name)}]`, `command = ${quoted(check.command)}`);
    if (check.requires) lines.push(`requires = ${list(check.requires)}`);
    if (check.verifies) lines.push(`verifies = ${quoted(check.verifies)}`);
    if (check.advisory !== undefined) lines.push(`advisory = ${check.advisory ? "true" : "false"}`);
    if (check.reuse !== undefined) lines.push(`reuse = ${check.reuse ? "true" : "false"}`);
  }
  return lines.join("\n") + "\n";
}

/** True when two forms write the same profile.toml. */
export function sameProfile(a: ProfileForm, b: ProfileForm): boolean {
  return profileToml(a) === profileToml(b);
}

export type ProfileReading = { parsed: ParsedProfile; error?: undefined } | { parsed?: undefined; error: string };

class TomlError extends Error {
  constructor(readonly line: number, message: string) {
    super(message);
  }
}

type TomlValue = string | number | boolean | string[];

/**
 * Reads profile.toml into the profile it describes, or says why it cannot:
 * "line 4: unknown key [commands] deploy". The same subset as the pack's
 * reader (lib/toml.sh): bare keys, [table] headers, quoted strings, whole
 * numbers and arrays of strings, with comments. Values the form has no place
 * for are refused rather than dropped, so a profile read here and written
 * back loses nothing but its comments and layout.
 */
export function readProfileToml(text: string): ProfileReading {
  try {
    return { parsed: profileOf(tokens(text)) };
  } catch (e) {
    if (e instanceof TomlError) return { error: `line ${e.line}: ${e.message}` };
    throw e;
  }
}

interface Entry { line: number; table: string; key: string; value: TomlValue }
interface Header { line: number; table: string }

function tokens(text: string): (Entry | Header)[] {
  const lines = text.replace(/\r\n?/g, "\n").split("\n");
  const out: (Entry | Header)[] = [];
  const seen = new Set<string>();
  let table = "";
  let L = 0;
  let P = 0;
  const ch = () => lines[L]?.charAt(P) ?? "";
  const fail = (message: string): never => { throw new TomlError(L + 1, message); };
  const skipWs = () => { while (ch() === " " || ch() === "\t") P++; };
  const arrayWs = (opened: number) => {
    for (;;) {
      skipWs();
      const c = ch();
      if (c !== "" && c !== "#") return;
      if (L >= lines.length - 1) { L = opened; fail("array is never closed (missing ])"); }
      L++; P = 0;
    }
  };
  const escapes: Record<string, string> = { '"': '"', "\\": "\\", n: "\n", t: "\t", r: "\r", b: "\b", f: "\f" };
  const basic = (): string => {
    P++;
    let out = "";
    for (;;) {
      const c = ch();
      if (c === "") fail('string is never closed (missing ")');
      P++;
      if (c === '"') return out;
      if (c === "\\") {
        const e = ch();
        if (e === "u") {
          const hex = lines[L]?.slice(P + 1, P + 5) ?? "";
          if (!/^[0-9A-Fa-f]{4}$/.test(hex)) fail("bad \\u escape: write four hex digits of a character");
          out += String.fromCharCode(parseInt(hex, 16));
          P += 5;
          continue;
        }
        const plain = escapes[e];
        if (plain === undefined) fail(`bad escape \\${e} in a string`);
        out += plain;
        P++;
        continue;
      }
      out += c;
    }
  };
  const literal = (): string => {
    P++;
    let out = "";
    for (;;) {
      const c = ch();
      if (c === "") fail("string is never closed (missing ')");
      P++;
      if (c === "'") return out;
      out += c;
    }
  };
  const array = (): string[] => {
    const opened = L;
    P++;
    const values: string[] = [];
    for (;;) {
      arrayWs(opened);
      let c = ch();
      if (c === "]") { P++; return values; }
      if (c === '"') values.push(basic());
      else if (c === "'") values.push(literal());
      else fail("arrays hold strings only, in quotes");
      arrayWs(opened);
      c = ch();
      if (c === ",") { P++; continue; }
      if (c === "]") { P++; return values; }
      fail("expected , or ] in the array");
    }
  };
  const value = (): TomlValue => {
    const c = ch();
    if (c === '"') return basic();
    if (c === "'") return literal();
    if (c === "[") return array();
    if (c === "" || c === "#") fail("missing value after =");
    let token = "";
    while (ch() !== "" && !/[ \t,#]/.test(ch())) { token += ch(); P++; }
    if (token === "true" || token === "false") return token === "true";
    if (/^-?(0|[1-9][0-9]*)$/.test(token)) return Number(token);
    return fail(`unsupported value ${token}: strings need quotes`);
  };
  for (L = 0; L < lines.length; L++) {
    P = 0;
    skipWs();
    let c = ch();
    if (c === "" || c === "#") continue;
    if (c === "[") {
      const match = /^\[\s*([A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*)\s*\]/.exec(lines[L]?.slice(P) ?? "");
      if (!match?.[1]) fail("bad table header: write [name] or [name.sub]");
      const name = match?.[1] ?? "";
      if (seen.has(name)) fail(`table [${name}] appears twice`);
      seen.add(name);
      table = name;
      out.push({ line: L + 1, table });
      P += match?.[0].length ?? 0;
    } else {
      let name = "";
      while (/[A-Za-z0-9_-]/.test(ch()) && ch() !== "") { name += ch(); P++; }
      if (!name) fail(`expected a key or a [table], found: ${lines[L]?.slice(P)}`);
      skipWs();
      if (ch() !== "=") fail(`expected = after ${name}`);
      P++;
      skipWs();
      const path = table ? `${table}.${name}` : name;
      if (seen.has(path)) fail(`${name} is set twice`);
      seen.add(path);
      const line = L + 1;
      out.push({ line, table, key: name, value: value() });
    }
    skipWs();
    c = ch();
    if (c !== "" && c !== "#") fail(`unexpected text after the value: ${lines[L]?.slice(P)}`);
  }
  return out;
}

const isOperation = (name: string): name is ProfileOperation => (profileOperations as readonly string[]).includes(name);

function profileOf(entries: (Entry | Header)[]): ParsedProfile {
  const parsed: ParsedProfile = { schema: 0, languages: [], surfaces: {}, commands: {} };
  const text = (entry: Entry): string => {
    if (typeof entry.value !== "string") throw new TomlError(entry.line, `${entry.key} needs a quoted string`);
    return entry.value;
  };
  for (const entry of entries) {
    if (!("key" in entry)) {
      const known = ["surfaces", "commands", "environment"].includes(entry.table) ||
        /^(surface_commands|final_checks)\.[A-Za-z0-9_-]+$/.test(entry.table);
      if (!known) throw new TomlError(entry.line, `unknown table [${entry.table}]`);
      if (entry.table === "environment") parsed.environment = {};
      const area = /^surface_commands\.(.+)$/.exec(entry.table)?.[1];
      if (area) parsed.surface_commands = { ...parsed.surface_commands, [area]: {} };
      const check = /^final_checks\.(.+)$/.exec(entry.table)?.[1];
      if (check) parsed.final_checks = { ...parsed.final_checks, [check]: { command: "" } };
      continue;
    }
    const { table, key: name, line, value } = entry;
    if (table === "" && name === "schema") {
      if (typeof value !== "number") throw new TomlError(line, "expected schema = 1");
      parsed.schema = value;
    } else if (table === "" && name === "languages") {
      if (!Array.isArray(value)) throw new TomlError(line, "languages needs a list of names");
      parsed.languages = value;
    } else if (table === "surfaces") {
      if (!Array.isArray(value)) throw new TomlError(line, `${name} needs a list of paths or globs`);
      parsed.surfaces[name] = value;
    } else if (table === "commands" && isOperation(name)) {
      parsed.commands[name] = text(entry);
    } else if (table === "environment" && (name === "health" || name === "url")) {
      parsed.environment = { ...parsed.environment, [name]: text(entry) };
    } else if (table.startsWith("surface_commands.") && (checkOperations as readonly string[]).includes(name)) {
      const area = table.slice("surface_commands.".length);
      parsed.surface_commands = { ...parsed.surface_commands, [area]: { ...parsed.surface_commands?.[area], [name]: text(entry) } };
    } else if (table.startsWith("final_checks.") && ["command", "verifies", "requires", "advisory", "reuse"].includes(name)) {
      const check = table.slice("final_checks.".length);
      const current: ProfileFinalCheck = parsed.final_checks?.[check] ?? { command: "" };
      let next: ProfileFinalCheck;
      if (name === "requires") {
        if (!Array.isArray(value)) throw new TomlError(line, "requires needs a list of commands");
        next = { ...current, requires: value };
      } else if (name === "advisory" || name === "reuse") {
        if (typeof value !== "boolean") throw new TomlError(line, `${name} needs true or false`);
        next = { ...current, [name]: value };
      } else {
        next = { ...current, [name]: text(entry) };
      }
      parsed.final_checks = { ...parsed.final_checks, [check]: next };
    } else {
      throw new TomlError(line, `unknown key ${table ? `${name} in [${table}]` : name}`);
    }
  }
  if (parsed.schema !== 1) throw new TomlError(1, "missing schema = 1");
  for (const [name, check] of Object.entries(parsed.final_checks ?? {})) {
    if (!check.command) throw new TomlError(1, `final_checks.${name} needs a command`);
  }
  return parsed;
}

/**
 * The [environment] of the profile gates run, or why there is none. A local
 * build needs start, stop, health and url; the pack refuses a profile that
 * has the table without all four.
 */
export function confirmedEnvironment(profile: {
  state: string;
  parsed?: ParsedProfile | null;
  confirmed?: { profile: string } | null;
}): { ready: true } | { ready: false; reason: "unconfirmed" | "no-environment" | "unreadable" } {
  const confirmed = profile.state === "confirmed" && profile.parsed ? profile.parsed
    : profile.confirmed ? readProfileToml(profile.confirmed.profile).parsed : undefined;
  if (!profile.confirmed && profile.state !== "confirmed") return { ready: false, reason: "unconfirmed" };
  if (!confirmed) return { ready: false, reason: "unreadable" };
  const environment = confirmed.environment;
  const complete = Boolean(environment?.health && environment.url && confirmed.commands.start && confirmed.commands.stop);
  return complete ? { ready: true } : { ready: false, reason: "no-environment" };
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
  for (const [check, final] of Object.entries(parsed.final_checks ?? {})) {
    const name = `final_checks.${check}`;
    const needs = final.requires?.length ? ` · needs ${final.requires.join(", ")}` : "";
    rows.push({ id: name, name, operation: check, scope: `Final check${final.advisory ? ", advisory" : ""}${final.reuse ? ", reused on the same files" : ""}${needs}`, command: final.command });
  }
  if (parsed.environment?.health) {
    rows.push({ id: "environment.health", name: "environment.health", operation: "health", scope: "Local build", command: parsed.environment.health });
  }
  return rows;
}
