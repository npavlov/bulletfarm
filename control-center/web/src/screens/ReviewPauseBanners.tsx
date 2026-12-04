import { useEffect, useState } from "react";
import type { components } from "../api/schema";
import { Banner } from "../design-system";

type ReviewOrder = components["schemas"]["ReviewOrder"];

export function ReviewPauseBanners() {
  const [paused, setPaused] = useState<ReviewOrder[]>([]);

  useEffect(() => {
    const controller = new AbortController();
    let timer: number;
    async function refresh() {
      try {
        const response = await fetch("/api/v1/review-orders", { signal: controller.signal });
        if (response.ok) {
          const { orders }: { orders: ReviewOrder[] } = await response.json();
          if (!controller.signal.aborted) setPaused(orders.filter((order) => !order.enabled && order.pauseReason));
        }
      } catch {
        // Keep the last known pauses while the control center reconnects.
      } finally {
        if (!controller.signal.aborted) timer = window.setTimeout(refresh, 15_000);
      }
    }
    void refresh();
    return () => { controller.abort(); window.clearTimeout(timer); };
  }, []);

  return <>{paused.map((order) => (
    <Banner key={order.name} tone="bad">
      Witness paused {order.host}/{order.repository} after {order.pauseReason}. Resume with bulletfarm order enable {order.name}.
    </Banner>
  ))}</>;
}
