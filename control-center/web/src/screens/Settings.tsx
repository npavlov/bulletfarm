import { useState } from "react";
import { Button, ErrorBoundary, PageHeader, Stack, TabPanel, Tabs } from "../design-system";
import { navigate } from "../routes";
import { settingsTabLabels, type SettingsTab } from "./areaTabs";
import { Devices } from "./Devices";
import { NetworkSettings } from "./NetworkSettings";
import { usePageFreshness } from "./pageFreshness";
import { useCloseOnViewChange } from "./pageTitle";
import { ProjectProfile } from "./ProjectProfile";
import { Rigs } from "./Rigs";
import { RunSettings } from "./RunSettings";


/**
 * Settings: Access (where the panel listens), Devices (pairing), Preferences (this device's defaults),
 * Project (the rig's project profile) and Rigs (the repositories bound to the city).
 */
export function Settings({ tab }: { tab: SettingsTab }) {
  const { freshness, Provider, report } = usePageFreshness();
  const [pairing, setPairing] = useState(false);
  const [adding, setAdding] = useState(false);
  useCloseOnViewChange(tab, () => { setPairing(false); setAdding(false); });
  const panelId = (id: SettingsTab) => `settings-${id}-panel`;
  return <Stack gap={5}>
    <PageHeader title="Settings" freshness={tab === "preferences" ? undefined : freshness}
      actions={tab === "devices" ? <Button tone="primary" icon="plus" onClick={() => setPairing(true)}>Pair a device</Button>
        : tab === "rigs" ? <Button tone="primary" icon="plus" onClick={() => setAdding(true)}>Add rig</Button> : undefined} />
    <Tabs label="Settings views" value={tab} panelId={panelId} onChange={next => navigate("settings/" + next)}
      items={(Object.keys(settingsTabLabels) as SettingsTab[]).map(id => ({ id, label: settingsTabLabels[id] }))} />
    <TabPanel id={panelId(tab)}>
      <Provider value={report}>
        <ErrorBoundary view={settingsTabLabels[tab]} resetKey={tab}>
          {tab === "access" && <NetworkSettings />}
          {tab === "devices" && <Devices pairing={pairing} onPairClose={() => setPairing(false)} />}
          {tab === "preferences" && <RunSettings />}
          {tab === "project" && <ProjectProfile />}
          {tab === "rigs" && <Rigs adding={adding} onAddClose={() => setAdding(false)} />}
        </ErrorBoundary>
      </Provider>
    </TabPanel>
  </Stack>;
}
