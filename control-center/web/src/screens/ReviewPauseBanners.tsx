import type { ReviewOrder } from "../api/reviewOrders";
import { Banner, Link } from "../design-system";

export function ReviewPauseBanners({ orders = [] }: { orders?: ReviewOrder[] }) {
  return <>{orders.map(order => (
    <Banner key={order.name} tone="bad" action={<Link href="#/automatizations/code-review">Open automation</Link>}>
      Code Review paused {order.host}/{order.repository} after {order.pauseReason}. Resume from the automation panel or with bulletfarm order enable {order.name}.
    </Banner>
  ))}</>;
}
