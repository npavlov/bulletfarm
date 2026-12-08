/** One call to the run API. Throws an Error carrying the server's message. */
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
    throw new Error(message || `Request failed (HTTP ${response.status}).`);
  }
  return body as T;
}

export function runPath(run: string, verb?: string): string {
  return `/api/v1/runs/${encodeURIComponent(run)}${verb ? "/" + verb : ""}`;
}

export function postJson(body: unknown): RequestInit {
  return { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) };
}
