import { useEffect, useRef, useState } from "react";
import { AppShell, Button, EmptyState, Link, PageHeader, Stack, Tabs, ToastProvider } from "./design-system";
import { ExampleScreen } from "./design-system/showcase/ExampleScreen";
import { Showcase } from "./design-system/showcase/Showcase";
import { BudgetWarnings } from "./screens/Budgets";
import { Guzzoline } from "./screens/Guzzoline";
import { Health } from "./screens/Health";
import { NetworkSettings } from "./screens/NetworkSettings";
import { RunSettings } from "./screens/RunSettings";
import { ReviewHistory } from "./screens/ReviewHistory";
import { ReviewOrders } from "./screens/ReviewOrders";
import { useReviewOrderFeed } from "./api/reviewOrders";
import { useQaOrderFeed } from "./api/qaOrders";
import { ReviewPauseBanners } from "./screens/ReviewPauseBanners";
import { Agents, AgentSession } from "./screens/Agents";
import { Automatizations, AutomationTypes, NewCodeReview, NewQA, ScheduledOrders } from "./screens/Automatizations";
import { RunDetail } from "./screens/RunDetail";
import { RunsList } from "./screens/RunsList";

const sections = [
  { id: "features", label: "Runs", icon: "copy" },
  { id: "agents", label: "Agents", icon: "architect" },
  { id: "automatizations", label: "Automations", icon: "witness" },
  { id: "guzzoline", label: "Guzzoline", icon: "guzzoline" },
  { id: "health", label: "Health", icon: "alert" },
  { id: "settings", label: "Settings", icon: "more" },
] as const;

function navigate(path: string) {
  window.location.hash = "/" + path;
}

export function App() {
  const [hash, setHash] = useState(() => window.location.hash);
  useEffect(() => {
    const onChange = () => setHash(window.location.hash);
    window.addEventListener("hashchange", onChange);
    return () => window.removeEventListener("hashchange", onChange);
  }, []);

  const [bookmark, query = ""] = hash.replace(/^#\/?/, "").split("?", 2) as [string, string?];
  const path = bookmark === "terminal" || !bookmark ? "features"
    : bookmark.replace(/^runs(?=\/|$)/, "features").replace(/^features\/new$/, "features").replace(/^witness(?=\/|$)/, "automatizations/code-review").replace(/^settings\/maintenance$/, "health");
  const creating = path === "automatizations/new" || path === "automatizations/new/code-review" || path === "automatizations/new/qa";
  const configured = path === "automatizations" || path === "automatizations/code-review";
  const reviewFeed = useReviewOrderFeed(creating || path.startsWith("showcase") ? "off" : configured ? "all" : "paused");
  const qaFeed = useQaOrderFeed(path === "automatizations" ? "all" : "off");
  const title = path === "features" ? "Runs"
    : path.startsWith("features/") ? "Run details"
      : path === "agents" ? "Agents"
        : path.startsWith("agents/") ? "Agent session"
          : path.startsWith("automatizations") ? "Automations"
            : path.startsWith("guzzoline") ? "Guzzoline"
              : path === "health" ? "Health"
                : path.startsWith("settings") ? "Settings"
                  : path.startsWith("showcase") ? "Showcase" : "Page not found";
  // Focus moves to the new view on navigation, not when only the list's filters in the query change.
  const previousPath = useRef(path);
  useEffect(() => {
    document.title = `${title} · Bullet Farm`;
    const changed = previousPath.current !== path;
    previousPath.current = path;
    if (changed) document.querySelector("main")?.focus();
  }, [path, title]);
  if (hash === "#/showcase") return <Showcase />;
  if (hash === "#/showcase/screen") return <ExampleScreen />;

  const run = /^features\/([a-z0-9][a-z0-9-]*)(?:\/(progress|questions|design|verification|changes|results|findings|tokens|environment|qa|feedback|terminal))?$/.exec(path);
  const session = /^agents\/([^/]+)$/.exec(path);
  let sessionId = "";
  if (session?.[1]) {
    try { sessionId = decodeURIComponent(session[1]); } catch { /* Invalid bookmark. */ }
  }
  const active = path.split("/")[0];
  let content;
  if (path === "features") {
    content = <RunsList query={query} />;
  } else if (run?.[1]) {
    content = <RunDetail key={run[1]} id={run[1]} view={run[2] || "progress"} />;
  } else if (path === "agents") {
    content = <Agents />;
  } else if (sessionId) {
    content = <AgentSession key={sessionId} id={sessionId} />;
  } else if (path === "automatizations") {
    content = <Automatizations feed={reviewFeed} qaFeed={qaFeed} onNew={() => navigate("automatizations/new")} />;
  } else if (path === "automatizations/new") {
    content = <AutomationTypes onCodeReview={() => navigate("automatizations/new/code-review")} onQA={() => navigate("automatizations/new/qa")} onCancel={() => navigate("automatizations")} />;
  } else if (path === "automatizations/new/code-review") {
    content = <NewCodeReview onSaved={() => navigate("automatizations")} onCancel={() => navigate("automatizations/new")} />;
  } else if (path === "automatizations/new/qa") {
    content = <NewQA onSaved={() => navigate("automatizations")} onCancel={() => navigate("automatizations/new")} />;
  } else if (path === "automatizations/scheduled") {
    content = <ScheduledOrders />;
  } else if (path === "automatizations/code-review" || path === "automatizations/code-review/history") {
    content = <Stack><Link href="#/automatizations">All automations</Link><PageHeader title="Code Review" actions={<Button onClick={() => navigate("automatizations/new")}>New Automations</Button>} />
      <Tabs label="Code Review views" variant="secondary" value={path} panelId={id => `${id.replaceAll("/", "-")}-panel`}
        items={[{ id: "automatizations/code-review", label: "Watches" }, { id: "automatizations/code-review/history", label: "Review history" }]} onChange={navigate} />
      <div role="tabpanel" id={`${path.replaceAll("/", "-")}-panel`} aria-labelledby={`${path.replaceAll("/", "-")}-panel-tab`}>
        {path.endsWith("/history") ? <ReviewHistory /> : <ReviewOrders feed={reviewFeed} />}
      </div></Stack>;
  } else if (["guzzoline", "guzzoline/budgets", "guzzoline/prices"].includes(path)) {
    content = <Stack><PageHeader title="Guzzoline" />
      <Tabs label="Guzzoline views" variant="secondary" value={path} onChange={navigate} panelId={id => `${id.replaceAll("/", "-")}-panel`}
        items={[{ id: "guzzoline", label: "Token spend" }, { id: "guzzoline/budgets", label: "Budgets" }, { id: "guzzoline/prices", label: "Model prices" }]} />
      <div role="tabpanel" id={`${path.replaceAll("/", "-")}-panel`} aria-labelledby={`${path.replaceAll("/", "-")}-panel-tab`}>
        <Guzzoline view={path} />
      </div></Stack>;
  } else if (path === "health") {
    content = <Health />;
  } else if (["settings", "settings/network"].includes(path)) {
    content = <Stack><PageHeader title="Settings" /><RunSettings /><NetworkSettings /></Stack>;
  } else {
    content = <EmptyState title="Page not found" action={<Button href="#/runs">Back to Runs</Button>}>This address does not open a view.</EmptyState>;
  }
  return <ToastProvider><AppShell layout="workspace" tabs={sections} active={active} onNavigate={navigate}
    banner={<>{!creating && path !== "guzzoline/budgets" && <BudgetWarnings />}<ReviewPauseBanners orders={reviewFeed.paused} /></>}>{content}</AppShell></ToastProvider>;
}
