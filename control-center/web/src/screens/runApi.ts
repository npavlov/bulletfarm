import { ApiError, apiError, isAbort } from "../api/client";

/** One call to the run API. Throws an ApiError carrying the server's message and detail. */
export async function runRequest<T>(path: string, init?: RequestInit): Promise<T> {
  let response: Response;
  try {
    response = await fetch(path, init);
  } catch (error) {
    // The browser's own words ("Failed to fetch") are kept as detail only.
    if (isAbort(error)) throw error;
    throw new ApiError("The control center could not be reached.", 0, "network", error instanceof Error ? error.message : String(error));
  }
  let body: unknown = undefined;
  try {
    body = await response.json();
  } catch {
    // An empty body is fine for a successful action.
  }
  if (!response.ok) throw apiError(response.status, body, "Request failed.");
  return body as T;
}

/** True when a failed call says the thing asked for does not exist. */
export function isNotFound(error: unknown): boolean {
  return error instanceof ApiError && error.status === 404;
}

export function runPath(run: string, verb?: string): string {
  return `/api/v1/runs/${encodeURIComponent(run)}${verb ? "/" + verb : ""}`;
}

export function postJson(body: unknown): RequestInit {
  return { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) };
}
