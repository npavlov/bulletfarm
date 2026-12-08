import { useState } from "react";
import type { ReviewOrder } from "../api/automations";
import { Banner, Button, Row } from "../design-system";
import { EnableAutomationDialog } from "./AutomationConfirm";
import { automationTitle } from "./automationWords";

/**
 * Code Review automations paused after repeated failures, shown on every page
 * but Automations (whose Rules tab shows its own). One banner at most: a
 * single pause names its rule and offers Resume…, several are counted.
 */
export function ReviewPauseBanners({ orders = [], onResumed }: { orders?: ReviewOrder[]; onResumed?: () => void }) {
  const [resuming, setResuming] = useState<ReviewOrder>();
  const [first] = orders;
  if (!first) return null;
  return <>
    {orders.length === 1
      ? <Banner tone="bad" detail={`bulletfarm order enable ${first.name}`} detailLabel="CLI equivalent"
        action={<Row gap={2}>
          <Button size="sm" onClick={() => setResuming(first)}>Resume…</Button>
          <Button size="sm" tone="ghost" href="#/automations/rules?state=paused">Open automations</Button>
        </Row>}>
        {automationTitle({ kind: "review", order: first })} is paused after {first.pauseReason}.
      </Banner>
      : <Banner tone="bad" action={<Button size="sm" href="#/automations/rules?state=paused">Open automations</Button>}>
        {orders.length} Code Review automations are paused after repeated failures.
      </Banner>}
    {resuming && <EnableAutomationDialog target={{ kind: "review", order: resuming }} onClose={() => setResuming(undefined)}
      onEnabled={() => onResumed?.()} />}
  </>;
}
