import { useEffect, useState } from "react";
import { ExampleScreen } from "./design-system/showcase/ExampleScreen";
import { RunTerminal } from "./screens/RunTerminal";
import { ReviewOrders } from "./screens/ReviewOrders";
import { Maintenance } from "./screens/Maintenance";
import { NetworkSettings } from "./screens/NetworkSettings";
import { Showcase } from "./design-system/showcase/Showcase";

function useHash(): string {
  const [hash, setHash] = useState(() => window.location.hash);
  useEffect(() => {
    const onChange = () => setHash(window.location.hash);
    window.addEventListener("hashchange", onChange);
    return () => window.removeEventListener("hashchange", onChange);
  }, []);
  return hash;
}

/**
 * Hash routes, so the Go service can serve dist/ as static files with no
 * rewrites.
 *   #/showcase         every component, in Night and Day side by side
 *   #/showcase/screen  a whole screen composed from the components
 */
export function App() {
  const hash = useHash();
  if (hash === "#/terminal") return <RunTerminal />;
  if (hash === "#/witness") return <ReviewOrders />;
  if (hash === "#/settings/maintenance") return <Maintenance />;
  if (hash === "#/settings/network") return <NetworkSettings />;
  if (hash === "#/showcase/screen") return <ExampleScreen />;
  return <Showcase />;
}
