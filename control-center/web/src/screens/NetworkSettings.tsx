import { useState } from "react";
import type { components } from "../api/schema";
import { json, problem, requestJSON } from "../api/client";
import { listensLocally } from "../api/localOrigin";
import { useResource } from "../api/resource";
import { Banner, Button, ConfirmDialog, KeyValue, Panel, Skeleton, Stack, Switch, Text, useToast } from "../design-system";
import { useReportFreshness } from "./pageFreshness";

type Settings = components["schemas"]["NetworkSettings"];
export const networkUrl = "/api/v1/network";

/**
 * Settings › Access: where the control center listens now and at its next
 * start. Opening it to the LAN, or closing it, confirms first: either way
 * changes who can reach the panel after a restart.
 */
export function NetworkSettings() {
  const toast = useToast();
  const network = useResource<Settings>(networkUrl, { interval: 0, failure: "Could not read the network settings." });
  useReportFreshness([network], "settings could not be read");
  const [confirm, setConfirm] = useState<boolean>();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const settings = network.data;

  async function save(lan: boolean) {
    setSaving(true);
    setError(undefined);
    try {
      network.setData(await requestJSON<Settings>(networkUrl, json("PUT", { access: lan ? "lan" : "local" }), "Could not save the network setting."));
      toast.show("ok", lan ? "LAN access turns on at the next start." : "LAN access turns off at the next start.");
      setConfirm(undefined);
    } catch (e) {
      setError(problem(e, "Could not save the network setting."));
    } finally {
      setSaving(false);
    }
  }

  return <Panel title="Listen address">
    {network.error && !settings ? <Banner tone="bad" detail={network.error.detail}
      action={<Button size="sm" onClick={network.refresh}>Retry</Button>}>{network.error.message}</Banner>
      : !settings ? <Skeleton label="Reading network settings" variant="line" lines={3} />
        : <Stack>
          <KeyValue items={[
            { label: "Listening now", value: settings.currentListen, data: true },
            { label: "At next start", value: settings.nextListen, data: true },
          ]} />
          {settings.currentListen !== settings.nextListen && <Banner tone="wait">Restart the control center to apply this change.</Banner>}
          {settings.startupOverride
            ? <Text variant="muted">A startup option sets the address. Start with -listen city to use the setting saved here.</Text>
            : <Stack gap={2}>
              <Switch label="Allow LAN access" checked={!listensLocally(settings.nextListen)} disabled={saving}
                stateWords={{ on: "on at next start", off: "off" }} onChange={setConfirm} />
              <Text variant="small">LAN access listens on every IPv4 interface after a restart. Other devices still need pairing.</Text>
            </Stack>}
        </Stack>}
    {confirm !== undefined && <ConfirmDialog open title={confirm ? "Allow LAN access?" : "Turn off LAN access?"} loading={saving}
      confirmLabel={confirm ? "Allow LAN access" : "Turn off LAN access"}
      onCancel={() => { if (!saving) { setConfirm(undefined); setError(undefined); } }} onConfirm={() => void save(confirm)}>
      <Stack>
        <Text>{confirm
          ? "Other devices on your network can reach the panel after the control center restarts. They still need pairing."
          : "After the control center restarts it listens on this machine only, and paired devices lose access."}</Text>
        {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
  </Panel>;
}
