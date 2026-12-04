/*
 * The brand art, read from the generated SVGs in brand/ (never redrawn here).
 * Each file is a grid of 1-unit <rect>s; it is parsed once into one path per
 * colour so components can render it inline and colour parts of it from
 * tokens. Not exported from the index.
 */
import markSvg from "../../../../brand/mark.svg?raw";
import faviconSvg from "../../../../brand/favicon.svg?raw";
import lockupDarkSvg from "../../../../brand/lockup-on-dark.svg?raw";
import lockupLightSvg from "../../../../brand/lockup-on-light.svg?raw";
import imperatorSvg from "../../../../brand/icon-imperator.svg?raw";
import witnessSvg from "../../../../brand/icon-witness.svg?raw";
import guzzolineSvg from "../../../../brand/icon-guzzoline.svg?raw";
import closeSvg from "../../../../brand/icon-close.svg?raw";
import checkSvg from "../../../../brand/icon-check.svg?raw";
import chevronDownSvg from "../../../../brand/icon-chevron-down.svg?raw";
import sortUpSvg from "../../../../brand/icon-sort-up.svg?raw";
import sortDownSvg from "../../../../brand/icon-sort-down.svg?raw";
import copySvg from "../../../../brand/icon-copy.svg?raw";
import moreSvg from "../../../../brand/icon-more.svg?raw";
import alertSvg from "../../../../brand/icon-alert.svg?raw";
import plusSvg from "../../../../brand/icon-plus.svg?raw";

interface Rect {
  x: number;
  y: number;
  width: number;
  height: number;
  fill: string;
}

/** One colour of a piece of pixel art. `fill: null` means "take currentColor". */
export interface PixelLayer {
  fill: string | null;
  d: string;
}

export interface PixelArt {
  width: number;
  height: number;
  layers: PixelLayer[];
}

function attr(source: string, name: string): string | undefined {
  return new RegExp(`\\b${name}="([^"]*)"`).exec(source)?.[1];
}

function parse(svg: string): { width: number; height: number; rects: Rect[] } {
  const viewBox = attr(svg, "viewBox")?.split(/\s+/).map(Number) ?? [];
  const width = viewBox[2] ?? 0;
  const height = viewBox[3] ?? 0;
  const rects: Rect[] = [];
  for (const match of svg.matchAll(/<rect\b([^>]*)\/>/g)) {
    const a = match[1] ?? "";
    rects.push({
      x: Number(attr(a, "x") ?? 0),
      y: Number(attr(a, "y") ?? 0),
      width: Number(attr(a, "width") ?? 0),
      height: Number(attr(a, "height") ?? 0),
      fill: attr(a, "fill") ?? "",
    });
  }
  return { width, height, rects };
}

function rectPath(r: Rect): string {
  return `M${r.x} ${r.y}h${r.width}v${r.height}h${-r.width}z`;
}

function layered(width: number, height: number, rects: { rect: Rect; fill: string | null }[]): PixelArt {
  const byFill = new Map<string | null, string[]>();
  for (const { rect, fill } of rects) {
    const list = byFill.get(fill) ?? [];
    list.push(rectPath(rect));
    byFill.set(fill, list);
  }
  return { width, height, layers: [...byFill].map(([fill, paths]) => ({ fill, d: paths.join("") })) };
}

/** Exactly as drawn. */
function asDrawn(svg: string): PixelArt {
  const { width, height, rects } = parse(svg);
  return layered(width, height, rects.map((rect) => ({ rect, fill: rect.fill })));
}

/** Single-colour art: every pixel takes currentColor. */
function inked(svg: string): PixelArt {
  const { width, height, rects } = parse(svg);
  return layered(width, height, rects.map((rect) => ({ rect, fill: null })));
}

/**
 * The lockup exists in two versions that differ only in the colour of the
 * word "BULLET". Pixels that differ between the two files take currentColor
 * (the text colour), so one inline lockup matches the brand in both themes.
 */
function themedLockup(dark: string, light: string): PixelArt {
  const a = parse(dark);
  const b = parse(light);
  if (a.rects.length !== b.rects.length) throw new Error("lockup files are out of step: rerun brand/generate.py");
  return layered(
    a.width,
    a.height,
    a.rects.map((rect, i) => ({ rect, fill: rect.fill === b.rects[i]?.fill ? rect.fill : null })),
  );
}

export const logoArt = {
  mark: asDrawn(markSvg),
  favicon: asDrawn(faviconSvg),
  lockup: themedLockup(lockupDarkSvg, lockupLightSvg),
} as const;

export const iconArt = {
  imperator: inked(imperatorSvg),
  witness: inked(witnessSvg),
  guzzoline: inked(guzzolineSvg),
  close: inked(closeSvg),
  check: inked(checkSvg),
  "chevron-down": inked(chevronDownSvg),
  "sort-up": inked(sortUpSvg),
  "sort-down": inked(sortDownSvg),
  copy: inked(copySvg),
  more: inked(moreSvg),
  alert: inked(alertSvg),
  plus: inked(plusSvg),
} as const;
