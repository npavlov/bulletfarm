import { useEffect, useState } from "react";
import { AppShell, EmptyState, Link, PageHeader, Stack, Tabs } from "./design-system";
import { ExampleScreen } from "./design-system/showcase/ExampleScreen";
import { Showcase } from "./design-system/showcase/Showcase";
import { BudgetWarnings } from "./screens/Budgets";
import { Guzzoline } from "./screens/Guzzoline";
import { Maintenance } from "./screens/Maintenance";
import { NetworkSettings } from "./screens/NetworkSettings";
import { ReviewHistory } from "./screens/ReviewHistory";
import { ReviewOrders } from "./screens/ReviewOrders";
import { ReviewPauseBanners } from "./screens/ReviewPauseBanners";
import { RunTerminal } from "./screens/RunTerminal";
import { RunView } from "./screens/RunView";
import { DispatchRun } from "./screens/DispatchRun";

const sections = [
  { id: "runs", label: "Runs", icon: "architect" },
  { id: "witness", label: "Witness", icon: "witness" },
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

  if (hash === "#/showcase") return <Showcase />;
  if (hash === "#/showcase/screen") return <ExampleScreen />;

  const path = hash.replace(/^#\/?/, "") || "runs";
  const run = /^runs\/([a-z0-9][a-z0-9-]*)(?:\/(progress|design|environment))?$/.exec(path);
  let active = path.split("/")[0];
  let content;
  if (path === "runs/new") {
    content = <Stack><Link href="#/runs">All runs</Link><PageHeader title="New run" />
      <DispatchRun onStarted={id => navigate("runs/" + encodeURIComponent(id))} /></Stack>;
  } else if (path === "terminal") {
    active = "runs";
    content = <Stack><Link href="#/runs">All runs</Link><RunTerminal /></Stack>;
  } else if (path === "runs" || run) {
    content = <RunView id={run?.[1] || ""} view={run?.[2] || "progress"} />;
  } else if (path === "witness" || path === "witness/history") {
    const history = path.endsWith("/history");
    content = <Stack><PageHeader title="Witness" />
      <Tabs label="Witness views" variant="secondary" value={history ? "witness/history" : "witness"}
        items={[{ id: "witness", label: "Watches" }, { id: "witness/history", label: "Review history" }]} onChange={navigate} />
      {history ? <ReviewHistory /> : <ReviewOrders />}</Stack>;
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
    content = <EmptyState title="Page not found">Return to <Link href="#/runs">all runs</Link>.</EmptyState>;
  }
  return <AppShell layout="workspace" tabs={sections} active={active} onNavigate={navigate}
    banner={<><BudgetWarnings /><ReviewPauseBanners /></>}>{content}</AppShell>;
}
