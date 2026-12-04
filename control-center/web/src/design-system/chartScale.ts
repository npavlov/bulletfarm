/* Pure helpers behind Chart: axis ticks, compact numbers, label thinning. */

const compactFormat = new Intl.NumberFormat("en-US", { notation: "compact", maximumSignificantDigits: 3 });

/** 1204880 → "1.2M", 125000 → "125K", 950 → "950". For axis labels. */
export function formatCompact(value: number): string {
  return compactFormat.format(value);
}

/** Drops float noise: 0.1 * 3 → 0.3. */
function clean(value: number): number {
  return Number(value.toPrecision(12));
}

/**
 * Ticks for a y-axis that starts at 0: 0, then three to five more at a round
 * step (1, 2, 2.5 or 5 times a power of ten); the last is `max` rounded up.
 * With `integer`, the step is a whole number, so small counts may get fewer
 * ticks ([0, 1, 2] for a max of 2). A max of 0 or less is treated as 1.
 */
export function niceTicks(max: number, integer = false): number[] {
  const top = Number.isFinite(max) && max > 0 ? max : 1;
  const magnitude = 10 ** Math.floor(Math.log10(top / 4));
  const candidates = [magnitude / 10, magnitude, magnitude * 10, magnitude * 100]
    .flatMap((m) => [1, 2, 2.5, 5].map((f) => clean(f * m)))
    .filter((step) => !integer || (step >= 1 && Number.isInteger(step)))
    .map((step) => ({ step, count: Math.ceil(top / step - 1e-9) }));

  const fitting = candidates
    .filter(({ count }) => count >= 3 && count <= 5)
    .sort((a, b) => Math.abs(a.count - 4) - Math.abs(b.count - 4) || a.step * a.count - b.step * b.count);
  // Only an integer scale over a tiny max fits nothing: take the smallest step that stays within five.
  const chosen = fitting[0] ?? candidates.filter(({ count }) => count <= 5).sort((a, b) => a.step - b.step)[0];
  const { step, count } = chosen ?? { step: top, count: 1 };
  return Array.from({ length: count + 1 }, (_, i) => clean(i * step));
}

/**
 * How many categories one x-axis label stands for: 1 shows every label, 2
 * every other one. `labelWidth` and `band` (the width of one category) are in
 * pixels.
 */
export function labelStep(labelWidth: number, band: number): number {
  if (!(band > 0)) return 1;
  return Math.max(1, Math.ceil(labelWidth / band));
}

/** Shortens text to `maxChars`, ending in "…" when it was cut. */
export function truncate(text: string, maxChars: number): string {
  if (text.length <= maxChars) return text;
  if (maxChars <= 1) return "…";
  return `${text.slice(0, maxChars - 1)}…`;
}
