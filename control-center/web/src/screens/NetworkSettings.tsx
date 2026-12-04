import { useEffect, useState } from "react";
import { Devices } from "./Devices";
import { Pairing } from "./Pairing";
import type { components } from "../api/schema";
import { Banner, KeyValue, Loader, PageHeader, Panel, Stack, Switch } from "../design-system";

type Settings = components["schemas"]["NetworkSettings"];

async function requestSettings(lan?: boolean): Promise<Settings> {
  const response = await fetch("/api/v1/network", lan === undefined ? {} : {
    method: "PUT",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ access: lan ? "lan" : "local" }),
  });
  if (!response.ok) {
    const detail = await response.json().catch(() => null);
    throw new Error(detail?.message || `Request failed (HTTP ${response.status}).`);
  }
  return response.json();
}

export function NetworkSettings() {
  const [settings, setSettings] = useState<Settings>();
  const [error, setError] = useState("");
  const [saving, setSaving] = useState(false);
  useEffect(() => {
    let active = true;
    requestSettings().then(
      (value) => { if (active) setSettings(value); },
      () => { if (active) setError("Could not read the network settings from the control center."); },
    );
    return () => { active = false; };
  }, []);

  async function save(lan: boolean) {
    setSaving(true);
    setError("");
    try {
      setSettings(await requestSettings(lan));
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save the network setting.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <Stack>
      <PageHeader title="NETWORK" />
      <Panel title="Listen address">
        {error && <Banner tone="bad">{error}</Banner>}
        {!settings && !error && <Loader label="Reading network settings" />}
        {settings && <>
          <KeyValue items={[
            { label: "Current listen address", value: settings.currentListen, data: true },
            { label: "At next start", value: settings.nextListen, data: true },
          ]} />
          {settings.startupOverride ? (
            <Banner tone="idle">A startup option controls the address. Start with -listen city to use the city setting.</Banner>
          ) : <>
            <Banner tone="idle">LAN access listens on all IPv4 interfaces after restart. Remote requests require a paired device.</Banner>
            <Switch label="Listen on the LAN at next start" checked={settings.nextListen === "0.0.0.0:7788"} onChange={save} disabled={saving} />
          </>}
          {settings.currentListen !== settings.nextListen && <Banner tone="wait">Restart the control center to apply this change.</Banner>}
        </>}
      </Panel>
      {settings && <Panel title="Device pairing"><Pairing /></Panel>}
      {settings && <Devices />}
    </Stack>
  );
}
