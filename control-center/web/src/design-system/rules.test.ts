/*
 * The design system's written rules (README.md), checked over the source:
 * tokens only outside tokens.css, and no hand-made controls in screens.
 */
import { readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const here = dirname(fileURLToPath(import.meta.url));
const src = join(here, "..");

function walk(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? walk(path) : [path];
  });
}

const sources = walk(src).filter(
  (path) => /\.(css|tsx?)$/.test(path) && !/\.test\.tsx?$/.test(path) && !path.startsWith(join(src, "test")),
);
const styled = sources.filter((path) => !path.endsWith("tokens.css"));

function offenders(files: string[], pattern: RegExp): string[] {
  return files.flatMap((path) =>
    readFileSync(path, "utf8")
      .split("\n")
      .map((line, i) => ({ line, i }))
      .filter(({ line }) => pattern.test(line))
      .map(({ line, i }) => `${relative(src, path)}:${i + 1}: ${line.trim()}`),
  );
}

describe("design system rules", () => {
  it("finds the sources it checks", () => {
    expect(styled.length).toBeGreaterThan(20);
  });

  it("has no raw colours outside tokens.css", () => {
    expect(offenders(styled, /#(?:[0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})\b(?!-)/i)).toEqual([]);
    expect(offenders(styled, /\b(?:rgba?|hsla?|oklch|lab)\(/)).toEqual([]);
  });

  it("never uses the raw palette outside tokens.css", () => {
    expect(offenders(styled, /--bf-raw-/)).toEqual([]);
  });

  it("has no pixel font sizes outside tokens.css", () => {
    expect(offenders(styled, /font-size:\s*[\d.]+px|\bfont:[^;]*\d+px/)).toEqual([]);
    expect(offenders(styled, /fontSize:\s*["']?\d/)).toEqual([]);
  });

  it("names no font outside tokens.css", () => {
    expect(offenders(styled, /font-family:(?!\s*(?:var\(|inherit))/)).toEqual([]);
    expect(offenders(styled, /Plex|Press Start|Courier|Menlo|Consolas/)).toEqual([]);
  });

  it("leaves controls to the design system: screens write no button, input, select, table or dialog", () => {
    const screens = sources.filter((path) => !path.startsWith(here));
    expect(offenders(screens, /<(button|input|select|textarea|table|dialog)\b/)).toEqual([]);
  });

  it("breaks layouts only at the documented widths: narrow 40rem, wide 56rem and the contents column at 64rem", () => {
    const widths = offenders(styled, /@media/).flatMap((line) =>
      [...line.matchAll(/(?:max|min)-width:\s*([^)\s]+)\s*\)/g)].map((match) => match[1]).filter((w) => !["40rem", "56rem", "64rem"].includes(w ?? ""))
        .map((w) => `${line} (${w})`));
    expect(widths).toEqual([]);
  });

  it("writes letter spacing and the modal backdrop with their tokens", () => {
    expect(offenders(styled, /letter-spacing:(?!\s*(?:var\(|normal|0;))/)).toEqual([]);
    expect(offenders(styled, /::backdrop/).length).toBeGreaterThan(0);
    expect(offenders(styled, /color-mix\(/)).toEqual([]);
  });

  it("imports tokens.css exactly once", () => {
    expect(offenders(sources, /^\s*@?import\s.*tokens\.css/)).toHaveLength(1);
  });
});
