import type { ReviewOrder } from "../api/reviewOrders";
import { Banner } from "../design-system";

export function ReviewPauseBanners({ orders = [] }: { orders?: ReviewOrder[] }) {
  return <>{orders.map(order => (
    <Banner key={order.name} tone="bad">
      Witness paused {order.host}/{order.repository} after {order.pauseReason}. Resume with bulletfarm order enable {order.name}.
    </Banner>
  ))}</>;
}
