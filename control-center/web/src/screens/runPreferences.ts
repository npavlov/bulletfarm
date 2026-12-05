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
