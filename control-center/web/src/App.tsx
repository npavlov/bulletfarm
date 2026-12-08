import { useEffect, useRef } from "react";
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
import { ReviewPauseBanners } from "./screens/ReviewPauseBanners";
import { RunDetail } from "./screens/RunDetail";
import { AutomationDetail } from "./screens/AutomationDetail";
import { useNeedsYouCount } from "./screens/runFeed";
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

const runViews = "progress|questions|design|verification|changes|results|findings|tokens|environment|qa|feedback|terminal";

function decode(value: string): string {
  try { return decodeURIComponent(value); } catch { return ""; }
}

/** "Rules · Automations": the document title before " · Bullet Farm". */
function titleOf(path: string): string {
  const area = path.split("/")[0];
  if (path === "runs") return "Runs";
  if (area === "runs") return "Run details";
  if (path === "agents") return "Agents";
  if (area === "agents") return "Agent session";
  if (/^automations\/rules\/[^/]+/.test(path)) return "Automation · Automations";
  if (area === "automations") {
    const view = path.startsWith("automations/new") ? "New automation" : automationsTabLabels[tabOf<AutomationsTab>(path, automationsTabLabels) ?? "rules"];
    return `${view} · Automations`;
  }
  if (path.startsWith("guzzoline/runs/")) return "Run spend · Guzzoline";
  if (area === "guzzoline") return `${guzzolineTabLabels[tabOf<GuzzolineTab>(path, guzzolineTabLabels) ?? "spend"]} · Guzzoline`;
  if (area === "health") return `${healthTabLabels[tabOf<HealthTab>(path, healthTabLabels) ?? "storage"]} · Health`;
  if (area === "settings") return `${settingsTabLabels[tabOf<SettingsTab>(path, settingsTabLabels) ?? "access"]} · Settings`;
  if (area?.startsWith("showcase")) return "Showcase";
  return "Page not found";
}

export function App() {
  const { path, query, area } = useRoute();
  const showcase = path.startsWith("showcase");
  // Paused Code Review automations: a banner everywhere but Automations, whose Rules tab shows its own, and the Automations count.
  const paused = useResource<{ orders: ReviewOrder[] }>(showcase ? "" : pausedReviewOrdersUrl,
    { failure: "Could not read paused automations.", events: ["order."] });
  const needsYou = useNeedsYouCount(!showcase);
  const title = titleOf(path);
  // Focus moves to the new view on navigation, not when only the list's filters in the query change.
  const previousPath = useRef(path);
  useEffect(() => {
    document.title = `${title} · Bullet Farm`;
    const changed = previousPath.current !== path;
    previousPath.current = path;
    if (changed) document.querySelector("main")?.focus();
  }, [path, title]);
  if (path === "showcase") return <Showcase />;
  if (path === "showcase/screen") return <ExampleScreen />;

  const run = new RegExp(`^runs/([a-z0-9][a-z0-9-]*)(?:/(${runViews}))?$`).exec(path);
  const session = /^agents\/([^/]+)$/.exec(path);
  const sessionId = session?.[1] ? decode(session[1]) : "";
  const runSpend = /^guzzoline\/runs\/([^/]+)$/.exec(path);
  const rule = /^automations\/rules\/((?:review|qa)-[^/]+)(?:\/(settings|edit))?$/.exec(path);
  let content;
  if (path === "runs") {
    content = <RunsList query={query} />;
  } else if (run?.[1]) {
    content = <RunDetail key={run[1]} id={run[1]} view={run[2] || "progress"} />;
  } else if (path === "agents") {
    content = <Agents query={query} />;
  } else if (sessionId) {
    content = <AgentSession key={sessionId} id={sessionId} />;
  } else if (/^automations\/(rules|history|schedule|new|new\/code-review|new\/qa)$/.test(path)) {
    content = <Automations path={path} query={query} />;
  } else if (rule?.[1] && decode(rule[1])) {
    content = <AutomationDetail key={rule[1]} name={decode(rule[1])} view={rule[2] === "settings" ? "settings" : rule[2] === "edit" ? "edit" : "activity"} />;
  } else if (runSpend?.[1] && decode(runSpend[1])) {
    content = <RunSpend key={runSpend[1]} id={decode(runSpend[1])} />;
  } else if (area === "guzzoline" && tabOf(path, guzzolineTabLabels) && path.split("/").length === 2) {
    content = <Guzzoline tab={tabOf(path, guzzolineTabLabels) as GuzzolineTab} query={query} />;
  } else if (area === "health" && tabOf(path, healthTabLabels) && path.split("/").length === 2) {
    content = <Health tab={tabOf(path, healthTabLabels) as HealthTab} />;
  } else if (area === "settings" && tabOf(path, settingsTabLabels) && path.split("/").length === 2) {
    content = <Settings tab={tabOf(path, settingsTabLabels) as SettingsTab} />;
  } else {
    content = <EmptyState title="Page not found" action={<Button href="#/runs">Back to Runs</Button>}>This address does not open a view.</EmptyState>;
  }
  const pausedOrders = paused.data?.orders?.filter(order => !order.enabled && order.pauseReason);
  // A count shows only something to act on; an unknown or zero count is left out.
  const tabs = sections.map(section => section.id === "runs" && needsYou
    ? { ...section, count: needsYou, countLabel: needsYou === 1 ? "run needs you" : "runs need you" }
    : section.id === "automations" && pausedOrders?.length
      ? { ...section, count: pausedOrders.length, countLabel: pausedOrders.length === 1 ? "automation paused" : "automations paused" }
      : section);
  return <ToastProvider><AppShell layout="workspace" tabs={tabs} active={area || undefined} onNavigate={navigate}
    banner={<>{path !== "guzzoline/budgets" && <BudgetWarnings />}
      {area !== "automations" && <ReviewPauseBanners orders={pausedOrders} onResumed={paused.refresh} />}</>}>
    <ErrorBoundary view={title.split(" · ")[0]} resetKey={path}>{content}</ErrorBoundary>
  </AppShell></ToastProvider>;
}
