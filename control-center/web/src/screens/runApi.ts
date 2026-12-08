import { apiError } from "../api/client";

/** One call to the run API. Throws an ApiError carrying the server's message and detail. */
export async function runRequest<T>(path: string, init?: RequestInit): Promise<T> {
  const response = await fetch(path, init);
  let body: unknown = undefined;
  try {
    body = await response.json();
  } catch {
    // An empty body is fine for a successful action.
  }
  if (!response.ok) throw apiError(response.status, body, "Request failed.");
  return body as T;
}

export function runPath(run: string, verb?: string): string {
  return `/api/v1/runs/${encodeURIComponent(run)}${verb ? "/" + verb : ""}`;
}

export function postJson(body: unknown): RequestInit {
  return { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) };
}
