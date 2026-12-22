import { useEffect, useState, type ReactNode } from "react";
import { AppShell, Button, EmptyState, ErrorBoundary, ToastProvider } from "./design-system";
import { ExampleScreen } from "./design-system/showcase/ExampleScreen";
import { Showcase } from "./design-system/showcase/Showcase";
import { pausedReviewOrdersUrl, type ReviewOrder } from "./api/automations";
import { useResource } from "./api/resource";
import { navigate, useRoute } from "./routes";
import { Agents, AgentSession } from "./screens/Agents";
import {
  automationsTabLabels, guzzolineTabLabels, healthTabLabels, settingsTabLabels, tabOf,
  type AutomationsTab, type GuzzolineTab, type HealthTab, type SettingsTab,
} from "./screens/areaTabs";
import { Automations } from "./screens/Automations";
import { BudgetWarnings } from "./screens/Budgets";
import { Guzzoline } from "./screens/Guzzoline";
import { Health } from "./screens/Health";
import { PageTitleSlot } from "./screens/pageTitle";
import { ReviewPauseBanners } from "./screens/ReviewPauseBanners";
import { RunDetail } from "./screens/RunDetail";
import { AutomationDetail } from "./screens/AutomationDetail";
import { useFailingQaAutomationCount, useQuietAgentCount } from "./screens/attention";
import { useNeedsYouCount } from "./screens/runFeed";
import { serviceContextUrl, type ServiceContext } from "./screens/Rigs";
import { RunsList } from "./screens/RunsList";
import { Settings } from "./screens/Settings";
import { RunSpend } from "./screens/Spend";

const sections = [
  { id: "runs", label: "Runs", icon: "copy" },
  { id: "agents", label: "Agents", icon: "architect" },
  { id: "automations", label: "Automations", icon: "witness" },
  { id: "guzzoline", label: "Guzzoline", icon: "guzzoline" },
  { id: "health", label: "Health", icon: "alert" },
  { id: "settings", label: "Settings", icon: "more" },
] as const;

const runViews = "progress|agents|questions|design|verification|changes|results|findings|tokens|environment|qa|feedback|terminal";

/** The Automations count: paused Code Review rules and failing AI Manual QA rules, named by what they are. */
function automationAttention(paused: number, failing: number): { count: number; countLabel: string } | undefined {
  const count = paused + failing;
  if (count === 0) return undefined;
  const plural = count !== 1;
  if (failing === 0) return { count, countLabel: plural ? "automations paused" : "automation paused" };
  if (paused === 0) return { count, countLabel: plural ? "automations failing" : "automation failing" };
  return { count, countLabel: "automations need attention" };
}

function decode(value: string): string {
  try { return decodeURIComponent(value); } catch { return ""; }
}

interface View {
  /** The document title before " · Bullet Farm": "Rules · Automations". */
  title: string;
  content: ReactNode;
}

/** A tab of an area with tabs ("guzzoline/prices"), or undefined when the path is anything else. */
function areaTab<T extends string>(path: string, area: string, wanted: string, labels: Record<T, string>): T | undefined {
  return area === wanted && path.split("/").length === 2 ? tabOf<T>(path, labels) : undefined;
}

/** The view a route opens and its title, decided together so the title always names what is shown. */
function viewOf(path: string, query: string, area: string): View {
  const run = new RegExp(`^runs/([a-z0-9][a-z0-9-]*)(?:/(${runViews}))?$`).exec(path);
  const session = /^agents\/([^/]+)$/.exec(path);
  const sessionId = session?.[1] ? decode(session[1]) : "";
  const runSpend = /^guzzoline\/runs\/([^/]+)$/.exec(path);
  const rule = /^automations\/rules\/((?:review|qa)-[^/]+)(?:\/(settings|edit))?$/.exec(path);
  const guzzoline = areaTab<GuzzolineTab>(path, area, "guzzoline", guzzolineTabLabels);
  const health = areaTab<HealthTab>(path, area, "health", healthTabLabels);
  const settings = areaTab<SettingsTab>(path, area, "settings", settingsTabLabels);
  if (path === "runs") return { title: "Runs", content: <RunsList query={query} /> };
  if (run?.[1]) return { title: "Run details", content: <RunDetail key={run[1]} id={run[1]} view={run[2] || "progress"} /> };
  if (path === "agents") return { title: "Agents", content: <Agents query={query} /> };
  if (sessionId) return { title: "Agent session", content: <AgentSession key={sessionId} id={sessionId} /> };
  if (/^automations\/(rules|history|schedule|new|new\/code-review|new\/qa)$/.test(path)) {
    const view = path.startsWith("automations/new") ? "New automation" : automationsTabLabels[tabOf<AutomationsTab>(path, automationsTabLabels) ?? "rules"];
    return { title: `${view} · Automations`, content: <Automations path={path} query={query} /> };
  }
  if (rule?.[1] && decode(rule[1])) {
    const view = rule[2] === "settings" ? "settings" : rule[2] === "edit" ? "edit" : "activity";
    return { title: "Automation · Automations", content: <AutomationDetail key={rule[1]} name={decode(rule[1])} view={view} /> };
  }
  if (runSpend?.[1] && decode(runSpend[1])) {
    return { title: "Run spend · Guzzoline", content: <RunSpend key={runSpend[1]} id={decode(runSpend[1])} /> };
  }
  if (guzzoline) return { title: `${guzzolineTabLabels[guzzoline]} · Guzzoline`, content: <Guzzoline tab={guzzoline} query={query} /> };
  if (health) return { title: `${healthTabLabels[health]} · Health`, content: <Health tab={health} /> };
  if (settings) return { title: `${settingsTabLabels[settings]} · Settings`, content: <Settings tab={settings} /> };
  return {
    title: "Page not found",
    content: <EmptyState title="Page not found" action={<Button href="#/runs">Back to Runs</Button>}>This address does not open a view.</EmptyState>,
  };
}

export function App() {
  const { path, query, area } = useRoute();
  const showcase = path.startsWith("showcase");
  // Paused Code Review automations: a banner everywhere but Automations, whose Rules tab shows its own, and the Automations count.
  const paused = useResource<{ orders: ReviewOrder[] }>(showcase ? "" : pausedReviewOrdersUrl,
    { failure: "Could not read paused automations.", events: ["order."] });
  const needsYou = useNeedsYouCount(!showcase);
  const quietAgents = useQuietAgentCount(!showcase);
  const failingQa = useFailingQaAutomationCount(!showcase);
  // The attached city and served rig: fixed while the service runs, so read once.
  const where = useResource<ServiceContext>(showcase ? "" : serviceContextUrl, { interval: 0, failure: "Could not read the city and rig." }).data;
  // A view may replace its route's title while it is shown: "Run not found".
  const [titleOverride, setTitleOverride] = useState<string>();
  const view = showcase ? { title: "Showcase", content: null } : viewOf(path, query, area);
  const title = titleOverride ?? view.title;
  useEffect(() => {
    document.title = `${title} · Bullet Farm`;
  }, [title]);
  if (path === "showcase") return <Showcase />;
  if (path === "showcase/screen") return <ExampleScreen />;

  const pausedOrders = paused.data?.orders?.filter(order => !order.enabled && order.pauseReason);
  const automationCount = automationAttention(pausedOrders?.length ?? 0, failingQa ?? 0);
  // A count shows only something to act on; an unknown or zero count is left out.
  const tabs = sections.map(section => section.id === "runs" && needsYou
    ? { ...section, count: needsYou, countLabel: needsYou === 1 ? "run needs you" : "runs need you" }
    : section.id === "agents" && quietAgents
      ? { ...section, count: quietAgents, countLabel: quietAgents === 1 ? "agent needs attention" : "agents need attention" }
      : section.id === "automations" && automationCount
        ? { ...section, ...automationCount }
        : section);
  // Focus moves to the new view on navigation, not when only the list's filters in the query change.
  const context = where?.cityName ? [
    { label: "City", value: where.cityName },
    { label: "Rig", value: where.rig || "none selected", href: "#/settings/rigs" },
  ] : undefined;
  return <ToastProvider><AppShell layout="workspace" tabs={tabs} focusKey={path} active={area || undefined} onNavigate={navigate} context={context}
    banner={<>{path !== "guzzoline/budgets" && <BudgetWarnings />}
      {area !== "automations" && <ReviewPauseBanners orders={pausedOrders} onResumed={paused.refresh} />}</>}>
    <PageTitleSlot.Provider value={setTitleOverride}>
      <ErrorBoundary view={title.split(" · ")[0]} resetKey={path}>{view.content}</ErrorBoundary>
    </PageTitleSlot.Provider>
  </AppShell></ToastProvider>;
}
