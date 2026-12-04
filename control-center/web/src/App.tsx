import { useEffect, useState } from "react";
import { AppShell, Button, EmptyState, Link, PageHeader, Stack, Tabs } from "./design-system";
import { ExampleScreen } from "./design-system/showcase/ExampleScreen";
import { Showcase } from "./design-system/showcase/Showcase";
import { BudgetWarnings } from "./screens/Budgets";
import { Guzzoline } from "./screens/Guzzoline";
import { Maintenance } from "./screens/Maintenance";
import { NetworkSettings } from "./screens/NetworkSettings";
import { ReviewHistory } from "./screens/ReviewHistory";
import { ReviewOrders } from "./screens/ReviewOrders";
import { useReviewOrderFeed } from "./api/reviewOrders";
import { ReviewPauseBanners } from "./screens/ReviewPauseBanners";
import { Agents, AgentSession } from "./screens/Agents";
import { Automatizations, AutomationTypes, NewCodeReview, ScheduledOrders } from "./screens/Automatizations";
import { RunView } from "./screens/RunView";
import { DispatchRun } from "./screens/DispatchRun";

const sections = [
  { id: "features", label: "Features", icon: "copy" },
  { id: "agents", label: "Agents", icon: "architect" },
  { id: "automatizations", label: "Automatizations", icon: "witness" },
  { id: "guzzoline", label: "Guzzoline", icon: "guzzoline" },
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

  const bookmark = hash.replace(/^#\/?/, "");
  const path = bookmark === "terminal" || !bookmark ? "features"
    : bookmark.replace(/^runs(?=\/|$)/, "features").replace(/^witness(?=\/|$)/, "automatizations/code-review");
  const creating = path === "automatizations/new" || path === "automatizations/new/code-review";
  const configured = path === "automatizations" || path === "automatizations/code-review";
  const reviewFeed = useReviewOrderFeed(creating || path.startsWith("showcase") ? "off" : configured ? "all" : "paused");
  if (hash === "#/showcase") return <Showcase />;
  if (hash === "#/showcase/screen") return <ExampleScreen />;

  const run = /^features\/([a-z0-9][a-z0-9-]*)(?:\/(progress|design|environment|terminal))?$/.exec(path);
  const session = /^agents\/([^/]+)$/.exec(path);
  let sessionId = "";
  if (session?.[1]) {
    try { sessionId = decodeURIComponent(session[1]); } catch { /* Invalid bookmark. */ }
  }
  const active = path.split("/")[0];
  let content;
  if (path === "features/new") {
    content = <Stack><Link href="#/features">All features</Link><PageHeader title="New feature" />
      <DispatchRun onStarted={id => navigate("features/" + encodeURIComponent(id))} /></Stack>;
  } else if (path === "features" || run) {
    content = <RunView id={run?.[1] || ""} view={run?.[2] || "progress"} />;
  } else if (path === "agents") {
    content = <Agents />;
  } else if (sessionId) {
    content = <AgentSession key={sessionId} id={sessionId} />;
  } else if (path === "automatizations") {
    content = <Automatizations feed={reviewFeed} onNew={() => navigate("automatizations/new")} />;
  } else if (path === "automatizations/new") {
    content = <AutomationTypes onCodeReview={() => navigate("automatizations/new/code-review")} />;
  } else if (path === "automatizations/new/code-review") {
    content = <NewCodeReview onSaved={() => navigate("automatizations")} onCancel={() => navigate("automatizations/new")} />;
  } else if (path === "automatizations/scheduled") {
    content = <ScheduledOrders />;
  } else if (path === "automatizations/code-review" || path === "automatizations/code-review/history") {
    content = <Stack><Link href="#/automatizations">All automatizations</Link><PageHeader title="Code review" actions={<Button onClick={() => navigate("automatizations/new")}>New Automations</Button>} />
      <Tabs label="Code review views" variant="secondary" value={path}
        items={[{ id: "automatizations/code-review", label: "Watches" }, { id: "automatizations/code-review/history", label: "Review history" }]} onChange={navigate} />
      {path.endsWith("/history") ? <ReviewHistory /> : <ReviewOrders feed={reviewFeed} />}</Stack>;
  } else if (["guzzoline", "guzzoline/budgets", "guzzoline/prices"].includes(path)) {
    content = <Stack><PageHeader title="Guzzoline" />
      <Tabs label="Guzzoline views" variant="secondary" value={path} onChange={navigate}
        items={[{ id: "guzzoline", label: "Token spend" }, { id: "guzzoline/budgets", label: "Budgets" }, { id: "guzzoline/prices", label: "Model prices" }]} />
      <Guzzoline view={path} /></Stack>;
  } else if (["settings", "settings/network", "settings/maintenance"].includes(path)) {
    content = <Stack><PageHeader title="Settings" />
      <Tabs label="Settings views" variant="secondary" value={path === "settings" ? "settings/network" : path} onChange={navigate}
        items={[{ id: "settings/network", label: "Network & devices" }, { id: "settings/maintenance", label: "Maintenance" }]} />
      {path.endsWith("/maintenance") ? <Maintenance /> : <NetworkSettings />}</Stack>;
  } else {
    content = <EmptyState title="Page not found">Return to <Link href="#/features">all features</Link>.</EmptyState>;
  }
  return <AppShell layout="workspace" tabs={sections} active={active} onNavigate={navigate}
    banner={<>{!creating && path !== "guzzoline/budgets" && <BudgetWarnings />}<ReviewPauseBanners orders={reviewFeed.paused} /></>}>{content}</AppShell>;
}
