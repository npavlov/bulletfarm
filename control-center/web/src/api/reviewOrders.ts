import { useCallback, useEffect, useRef, useState } from "react";
import type { components } from "./schema";

export type ReviewOrder = components["schemas"]["ReviewOrder"];

export async function reviewOrderRequest(path: string, options?: RequestInit) {
  const response = await fetch("/api/v1/review-orders" + path, options);
  if (!response.ok) {
    const detail = await response.json().catch(() => null);
    throw new Error(detail?.message || `The watch request failed (HTTP ${response.status}).`);
  }
  return response;
}

// One feed backs both the city-wide pause warnings and the configured list.
// Starting the creation flow suspends the feed and keeps known warnings.
export function useReviewOrderFeed(mode: "all" | "paused" | "off") {
  const [orders, setOrders] = useState<ReviewOrder[]>();
  const [paused, setPaused] = useState<ReviewOrder[]>([]);
  const [error, setError] = useState("");
  const pending = useRef<AbortController>();
  const refresh = useCallback(async () => {
    if (mode === "off") return;
    pending.current?.abort();
    const controller = new AbortController();
    pending.current = controller;
    try {
      const response = await reviewOrderRequest(mode === "paused" ? "?pausedOnly=true" : "", { signal: controller.signal });
      const body: { orders: ReviewOrder[] } = await response.json();
      if (!controller.signal.aborted) {
        if (mode === "all") setOrders(body.orders);
        setPaused(body.orders.filter(order => !order.enabled && order.pauseReason));
        setError("");
      }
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
    // A StrictMode probe unmounts synchronously. Defer the initial read
    // until the committed view is known.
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
  return { orders, paused, error, refresh };
}

export type ReviewOrderFeed = ReturnType<typeof useReviewOrderFeed>;
