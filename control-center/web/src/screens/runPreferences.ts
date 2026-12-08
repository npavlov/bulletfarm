export type RunMode = "manual" | "automatic";

export const RUN_MODE_STORAGE_KEY = "bulletfarm.run-mode";

/** A per-device panel preference; each dispatch still confirms its explicit mode. */
export function readDefaultRunMode(): RunMode {
  try {
    return window.localStorage.getItem(RUN_MODE_STORAGE_KEY) === "automatic" ? "automatic" : "manual";
  } catch {
    return "manual";
  }
}

export function storeDefaultRunMode(mode: RunMode): void {
  try {
    window.localStorage.setItem(RUN_MODE_STORAGE_KEY, mode);
  } catch {
    // The current settings view still reflects the choice when storage is blocked.
  }
}

export const RUNS_VIEW_STORAGE_KEY = "bulletfarm.runs-view";

/** The runs list's last tab, filters and sort, as its hash query ("tab=active&type=feature"). */
export function readRunsView(): string {
  try {
    return window.localStorage.getItem(RUNS_VIEW_STORAGE_KEY) ?? "";
  } catch {
    return "";
  }
}

export function storeRunsView(query: string): void {
  try {
    if (query) window.localStorage.setItem(RUNS_VIEW_STORAGE_KEY, query);
    else window.localStorage.removeItem(RUNS_VIEW_STORAGE_KEY);
  } catch {
    // The URL still carries the view when storage is blocked.
  }
}

/** Where "← Runs" goes: the list as it was last left. */
export function runsListHref(): string {
  const query = readRunsView();
  return "#/runs" + (query ? "?" + query : "");
}
