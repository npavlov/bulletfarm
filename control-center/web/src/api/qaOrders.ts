import { useCallback, useEffect, useRef, useState } from "react";
import type { components } from "./schema";

export type QaOrder = components["schemas"]["QaOrder"];

export async function qaOrderRequest(path: string, options?: RequestInit) {
  const response = await fetch("/api/v1/qa-orders" + path, options);
  if (!response.ok) {
    const detail = await response.json().catch(() => null);
    throw new Error(detail?.message || `The QA automation request failed (HTTP ${response.status}).`);
  }
  return response;
}

export function useQaOrderFeed(mode: "all" | "off") {
  const [orders, setOrders] = useState<QaOrder[]>();
  const [error, setError] = useState("");
  const pending = useRef<AbortController>();
  const refresh = useCallback(async () => {
    if (mode === "off") return;
    pending.current?.abort();
    const controller = new AbortController();
    pending.current = controller;
    try {
      const response = await qaOrderRequest("", { signal: controller.signal });
      const body: { orders: QaOrder[] } = await response.json();
      if (!controller.signal.aborted) { setOrders(body.orders); setError(""); }
    } catch (e) {
      if (!controller.signal.aborted) setError((e as Error).message);
    } finally {
      if (pending.current === controller) pending.current = undefined;
    }
  }, [mode]);
  useEffect(() => {
    if (mode === "off") return;
    let mounted = true;
    function refreshVisible() {
      if (mounted && !document.hidden && !pending.current) void refresh();
    }
    queueMicrotask(refreshVisible);
    document.addEventListener("visibilitychange", refreshVisible);
    const timer = window.setInterval(refreshVisible, 15000);
    return () => {
      mounted = false;
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", refreshVisible);
      pending.current?.abort();
      pending.current = undefined;
    };
  }, [mode, refresh]);
  return { orders, error, refresh };
}

export type QaOrderFeed = ReturnType<typeof useQaOrderFeed>;
