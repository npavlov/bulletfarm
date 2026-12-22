/*
 * Number formats shared by the areas outside Runs. Tokens and costs are in
 * runWords.ts (formatTokens, formatCost) and are re-exported here.
 */
export { formatCost, formatTokens } from "./runWords";

const units = ["B", "KiB", "MiB", "GiB", "TiB"];

/** 4321 → "4.2 KiB". */
export function formatBytes(value: number): string {
  let scaled = Math.abs(value);
  let unit = 0;
  while (scaled >= 1024 && unit < units.length - 1) {
    scaled /= 1024;
    unit++;
  }
  const digits = unit > 0 && scaled < 10 ? 1 : 0;
  return `${value < 0 ? "−" : ""}${scaled.toFixed(digits)} ${units[unit]}`;
}

/** A signed change in bytes: "+120 KiB", "−4.0 KiB", "0 B". */
export function formatByteDelta(value: number): string {
  return (value > 0 ? "+" : "") + formatBytes(value);
}

/** Seconds as "42 s"; "Unknown" when not measured. */
export function formatSeconds(value: number | null | undefined): string {
  return value == null ? "Unknown" : `${value.toLocaleString("en-US")} s`;
}

/** Seconds in the largest two units: "42 s", "6 min 4 s", "6 h 18 min". */
export function formatDuration(seconds: number): string {
  if (seconds < 60) return `${seconds} s`;
  const [big, small, unit, rest] = seconds < 3600
    ? [Math.floor(seconds / 60), seconds % 60, "min", "s"]
    : [Math.floor(seconds / 3600), Math.floor((seconds % 3600) / 60), "h", "min"];
  return small ? `${big} ${unit} ${small} ${rest}` : `${big} ${unit}`;
}

/** A count with its noun: 1 rule, 3 rules. */
export function plural(count: number, one: string, many = one + "s"): string {
  return `${count.toLocaleString("en-US")} ${count === 1 ? one : many}`;
}

/** A usage group's row ID. A session's overhead is its own line next to the claimed work of the same key. */
export function usageGroupId(group: { key: string; label: string; sessionOverhead: boolean }): string {
  return `${group.key || group.label}${group.sessionOverhead ? ":session-overhead" : ""}`;
}

/** A usage line's name, marked when it is a session's responses outside its claimed step. */
export function overheadLabel(label: string, sessionOverhead: boolean): string {
  return sessionOverhead ? `${label} · session overhead` : label;
}
