/*
 * The one way screens call the control center. A failed call throws an
 * ApiError carrying the server's one-sentence message and, separately, its
 * technical detail (gc's output), so a screen can show the sentence and put
 * the detail behind "Technical details".
 */

export class ApiError extends Error {
  /** HTTP status; 0 when the control center could not be reached. */
  readonly status: number;
  /** The server's stable machine-readable code, when it sent one. */
  readonly code: string;
  /** Technical detail for diagnosis: gc's command and output. Empty when there is none. */
  readonly detail: string;

  constructor(message: string, status: number, code = "", detail = "") {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.detail = detail;
  }
}

function isAbort(error: unknown): boolean {
  return error instanceof DOMException ? error.name === "AbortError" : (error as Error | null)?.name === "AbortError";
}

/** A JSON request body: `fetch(url, json("PUT", { enabled: true }))`. */
export function json(method: string, body?: unknown): RequestInit {
  return body === undefined
    ? { method }
    : { method, headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) };
}

/**
 * Calls the API and returns the response when it succeeded. A failure throws
 * ApiError: `fallback` is the sentence used when the server sent none.
 * An aborted request rethrows the AbortError, which callers ignore.
 */
export async function request(url: string, init?: RequestInit, fallback = "The request failed."): Promise<Response> {
  let response: Response;
  try {
    response = init === undefined ? await fetch(url) : await fetch(url, init);
  } catch (error) {
    if (isAbort(error)) throw error;
    throw new ApiError("The control center could not be reached.", 0, "network", error instanceof Error ? error.message : String(error));
  }
  if (response.ok) return response;
  let body: { error?: unknown; message?: unknown; detail?: unknown } | null = null;
  try {
    body = await response.json();
  } catch {
    // No JSON body: the fallback sentence stands.
  }
  const status = response.status ?? 0;
  const message = typeof body?.message === "string" && body.message ? body.message : `${fallback.replace(/\.$/, "")} (HTTP ${status}).`;
  throw new ApiError(message, status, typeof body?.error === "string" ? body.error : "",
    typeof body?.detail === "string" ? body.detail : "");
}

/** Calls the API and parses its JSON answer; undefined for 204 No Content. */
export async function requestJSON<T>(url: string, init?: RequestInit, fallback?: string): Promise<T> {
  const response = await request(url, init, fallback);
  if (response.status === 204) return undefined as T;
  return (await response.json()) as T;
}

/** The sentence and detail of any thrown value, for a Banner or a Toast. */
export function problem(error: unknown, fallback: string): { message: string; detail?: string } {
  if (error instanceof ApiError) return { message: error.message || fallback, ...(error.detail ? { detail: error.detail } : {}) };
  if (error instanceof Error && error.message) return { message: error.message };
  return { message: fallback };
}

export { isAbort };
