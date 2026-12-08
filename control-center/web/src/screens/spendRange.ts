/*
 * Guzzoline › Spend's date range, kept in the address: all recorded, the last
 * 7 or 30 UTC days, or a custom From and To (both included).
 */
import type { SegmentOptions } from "../design-system";

export type Range = "all" | "7d" | "30d" | "custom";
export const ranges: SegmentOptions<Range> = [
  { value: "all", label: "All" }, { value: "7d", label: "7 days" }, { value: "30d", label: "30 days" }, { value: "custom", label: "Custom" },
];
const dayPattern = /^\d{4}-\d{2}-\d{2}$/;

/** A UTC day, YYYY-MM-DD, `back` days before `now`. */
export function utcDay(now: Date, back = 0): string {
  return new Date(now.getTime() - back * 86_400_000).toISOString().slice(0, 10);
}

export interface SpendRange {
  range: Range;
  /** Sent to the API; both included. */
  from?: string;
  to?: string;
  /** For the totals: "Last 7 days (UTC)". */
  words: string;
  /** Why a custom range cannot be used as typed. */
  problem?: string;
}

/** Reads the range from the address (?range=7d, or ?range=custom&from=…&to=…). */
export function spendRange(params: URLSearchParams, now = new Date()): SpendRange {
  const range = (ranges.find(r => r.value === params.get("range"))?.value ?? "all") as Range;
  if (range === "7d") return { range, from: utcDay(now, 6), words: "Last 7 days (UTC)" };
  if (range === "30d") return { range, from: utcDay(now, 29), words: "Last 30 days (UTC)" };
  if (range !== "custom") return { range, words: "All recorded" };
  const from = dayPattern.test(params.get("from") ?? "") ? params.get("from") as string : undefined;
  const to = dayPattern.test(params.get("to") ?? "") ? params.get("to") as string : undefined;
  if (from && to && from > to) return { range, from, words: `From ${from} (UTC)`, problem: "Choose a day on or after From." };
  const words = from && to ? `${from} to ${to} (UTC)` : from ? `From ${from} (UTC)` : to ? `Until ${to} (UTC)` : "All recorded";
  return { range, from, to, words };
}

