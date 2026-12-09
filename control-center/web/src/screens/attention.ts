/*
 * Attention counts for the navigation: live agent sessions gone quiet and AI
 * Manual QA automations whose last run failed. Each is derived from a read a
 * page already makes, so the count and the page agree. A count is undefined
 * until known, so the navigation leaves it out rather than showing 0.
 */
import { automationEvents, qaOrdersUrl, type QaOrder } from "../api/automations";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import { sessionNeedsAttention } from "./vocabulary";

/** The live sessions, as the Agents page's Live view reads them. */
export const liveAgentsUrl = "/api/v1/agents?state=active";

/** Quiet is a matter of time, not of a change: the count is read again every minute and on no event. */
const quietInterval = 60_000;

/** How many live agent sessions need a person: running but quiet past the threshold, or failed. */
export function useQuietAgentCount(enabled: boolean): number | undefined {
  const sessions = useResource<components["schemas"]["AgentSessionList"]>(enabled ? liveAgentsUrl : "",
    { failure: "Could not read agent sessions.", interval: quietInterval });
  const list = sessions.data?.agents;
  if (!Array.isArray(list)) return undefined;
  const now = Date.now();
  return list.filter(session => sessionNeedsAttention(session.state, session.lastActiveAt, now)).length;
}

/** An enabled AI Manual QA automation whose most recent run failed or was blocked. */
export function qaAutomationFailing(order: Pick<QaOrder, "enabled" | "lastOutcome">): boolean {
  return order.enabled && (order.lastOutcome === "failed" || order.lastOutcome === "blocked");
}

/** How many enabled AI Manual QA automations failed on their last run. */
export function useFailingQaAutomationCount(enabled: boolean): number | undefined {
  const orders = useResource<{ orders: QaOrder[] }>(enabled ? qaOrdersUrl : "",
    { failure: "Could not read the AI Manual QA automations.", events: automationEvents });
  const list = orders.data?.orders;
  return Array.isArray(list) ? list.filter(qaAutomationFailing).length : undefined;
}
