/*
 * Contrast over both themes. jsdom computes no styles, so this reads
 * tokens.css itself: it resolves every semantic colour of Night and Day to a
 * hex value and checks the pairs components actually draw.
 */
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";

const tokensCss = readFileSync(join(dirname(fileURLToPath(import.meta.url)), "tokens.css"), "utf8");

type Palette = Record<string, string>;

function block(css: string, selector: string): string {
  const start = css.indexOf(`${selector} {`);
  if (start < 0) throw new Error(`tokens.css has no block for ${selector}`);
  const open = css.indexOf("{", start);
  return css.slice(open + 1, css.indexOf("}", open));
}

function declarations(body: string): Palette {
  const out: Palette = {};
  for (const m of body.matchAll(/(--bf-[\w-]+)\s*:\s*([^;]+);/g)) {
    out[m[1] as string] = (m[2] as string).trim();
  }
  return out;
}

function resolve(scope: Palette): Palette {
  const out: Palette = {};
  const lookup = (name: string, depth = 0): string => {
    const value = scope[name];
    if (value === undefined) throw new Error(`${name} is not defined`);
    const ref = /^var\((--bf-[\w-]+)\)$/.exec(value);
    if (ref && depth < 10) return lookup(ref[1] as string, depth + 1);
    return value;
  };
  for (const name of Object.keys(scope)) out[name] = lookup(name);
  return out;
}

const root = declarations(block(tokensCss, ":root"));
const nightOwn = declarations(block(tokensCss, ':root,\n[data-theme="dark"]'));
const dayOwn = declarations(block(tokensCss, '[data-theme="light"]'));
const night = resolve({ ...root, ...nightOwn });
const day = resolve({ ...root, ...nightOwn, ...dayOwn });

function luminance(hex: string): number {
  const h = hex.replace("#", "");
  const channel = (i: number) => {
    const c = parseInt(h.slice(i, i + 2), 16) / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * channel(0) + 0.7152 * channel(2) + 0.0722 * channel(4);
}

function contrast(a: string, b: string): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x) as [number, number];
  return (hi + 0.05) / (lo + 0.05);
}

const TEXT = 4.5; // WCAG AA, normal text
const UI = 3; // WCAG AA, non-text: control edges, focus ring

/** [foreground, background, minimum]. The pairs components draw. */
const pairs: [string, string, number][] = [
  // Body and secondary text on every ground
  ...["--bf-bg", "--bf-bg-sunken", "--bf-surface", "--bf-surface-hover"].map(
    (bg) => ["--bf-text", bg, TEXT] as [string, string, number],
  ),
  ...["--bf-bg", "--bf-bg-sunken", "--bf-surface"].map(
    (bg) => ["--bf-text-muted", bg, TEXT] as [string, string, number],
  ),
  // The accent: buttons, selected tabs and options, titles and links
  ["--bf-on-accent", "--bf-accent", TEXT],
  ["--bf-on-accent", "--bf-accent-hover", TEXT],
  ["--bf-on-accent-pressed", "--bf-accent-pressed", TEXT],
  ["--bf-accent-text", "--bf-bg", TEXT],
  ["--bf-accent-text", "--bf-surface", TEXT],
  // States as fills (Pill, Banner, Button danger) and as text (errors, over budget)
  ["--bf-on-ok", "--bf-ok", TEXT],
  ["--bf-on-wait", "--bf-wait", TEXT],
  ["--bf-on-bad", "--bf-bad", TEXT],
  ["--bf-on-idle", "--bf-idle", TEXT],
  // Idle SegmentBar units on a RunCard or a Panel
  ["--bf-idle-mark", "--bf-bg", UI],
  ["--bf-idle-mark", "--bf-surface", UI],
  ["--bf-bad-text", "--bf-bg", TEXT],
  ["--bf-bad-text", "--bf-bg-sunken", TEXT],
  ["--bf-bad-text", "--bf-surface", TEXT],
  // Control edges and the focus ring
  ["--bf-border-control", "--bf-bg", UI],
  ["--bf-border-control", "--bf-bg-sunken", UI],
  ["--bf-border-control", "--bf-surface", UI],
  ["--bf-bad-text", "--bf-bg-sunken", UI],
  ["--bf-focus", "--bf-bg", UI],
  ["--bf-focus", "--bf-surface", UI],
  ["--bf-focus", "--bf-bg-sunken", UI],
  // An enabled switch: the track against its ground
  ["--bf-ok", "--bf-bg-sunken", UI],
  ["--bf-ok", "--bf-surface", UI],
  // Diff lines: code and line numbers on added and removed lines
  ["--bf-text", "--bf-diff-add", TEXT],
  ["--bf-text", "--bf-diff-del", TEXT],
  ["--bf-text-muted", "--bf-diff-add", TEXT],
  ["--bf-text-muted", "--bf-diff-del", TEXT],
  // Changed words inside a line, and a deep-linked line with its numbers
  ["--bf-text", "--bf-diff-add-word", TEXT],
  ["--bf-text", "--bf-diff-del-word", TEXT],
  ["--bf-text", "--bf-diff-target", TEXT],
  ["--bf-text-muted", "--bf-diff-target", TEXT],
  // Chart series against the panel and the page
  ...["--bf-chart-1", "--bf-chart-2", "--bf-chart-3", "--bf-chart-4"].flatMap((series) =>
    ["--bf-surface", "--bf-bg"].map((bg) => [series, bg, UI] as [string, string, number]),
  ),
  // The pairing QR code: scanners want strong contrast
  ["--bf-qr-dark", "--bf-qr-light", 7],
  // The browser terminal: its text, cursor and the text over a selection
  ["--bf-terminal-text", "--bf-terminal-bg", TEXT],
  ["--bf-terminal-cursor", "--bf-terminal-bg", UI],
  ["--bf-terminal-text", "--bf-terminal-selection", TEXT],
];

describe("tokens.css", () => {
  it.each([
    ["Night", night],
    ["Day", day],
  ])("gives every semantic colour a hex value in %s", (_, palette) => {
    const semantic = Object.keys(nightOwn).filter((name) => name !== "color-scheme");
    for (const name of semantic) expect(palette[name], name).toMatch(/^#[0-9a-f]{6}$/i);
  });

  it("gives Day its own value for every Night colour that is not shared on purpose", () => {
    const shared = new Set(Object.keys(nightOwn).filter((n) => !(n in dayOwn)));
    expect([...shared]).toEqual([]);
  });

  for (const [themeName, palette] of [
    ["Night", night],
    ["Day", day],
  ] as const) {
    describe(`contrast in ${themeName}`, () => {
      it.each(pairs)("%s on %s is at least %s:1", (fg, bg, min) => {
        const ratio = contrast(palette[fg] as string, palette[bg] as string);
        expect(ratio, `${fg} ${palette[fg]} on ${bg} ${palette[bg]}: ${ratio.toFixed(2)}:1`).toBeGreaterThanOrEqual(min);
      });
    });
  }
});
