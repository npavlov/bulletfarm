import { ApiError } from "../api/client";

/** One call to the run API. Throws an ApiError carrying the server's message and the HTTP status. */
export async function runRequest<T>(path: string, init?: RequestInit): Promise<T> {
  const response = await fetch(path, init);
  let body: unknown = undefined;
  try {
    body = await response.json();
  } catch {
    // An empty body is fine for a successful action.
  }
  if (!response.ok) {
    const message = body && typeof body === "object" && "message" in body ? String((body as { message: unknown }).message) : "";
    throw new ApiError(message || `Request failed (HTTP ${response.status}).`, response.status ?? 0);
  }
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
