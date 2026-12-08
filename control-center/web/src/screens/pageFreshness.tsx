/*
 * A page with tabs has one Freshness, in its header, but each tab reads its
 * own data. The page provides a slot; the tab on screen reports into it.
 */
import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import { Freshness, type FreshnessProps } from "../design-system";
import { freshnessOf, type ResourceState } from "../api/resource";

const Slot = createContext<((report: FreshnessProps | undefined) => void) | null>(null);

/** The page's half: the Freshness to put in the PageHeader, and the provider around its tab panel. */
export function usePageFreshness(): { freshness: ReactNode; Provider: typeof Slot.Provider; report: (value: FreshnessProps | undefined) => void } {
  const [report, setReport] = useState<FreshnessProps>();
  return { freshness: report ? <Freshness {...report} /> : undefined, Provider: Slot.Provider, report: setReport };
}

/** The tab's half: reports how fresh its resources are, and clears the report when it leaves. */
export function useReportFreshness(resources: readonly ResourceState[], reason: string) {
  const report = useContext(Slot);
  const value = freshnessOf(resources, reason);
  const key = value ? `${value.state}|${value.at?.getTime() ?? ""}|${value.reason ?? ""}` : "";
  // The refresh function changes identity each render; the report is replaced only when what it shows changes.
  useEffect(() => {
    report?.(value);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [report, key]);
  useEffect(() => () => report?.(undefined), [report]);
}
