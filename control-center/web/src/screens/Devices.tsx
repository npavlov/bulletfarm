import { useState } from "react";
import type { components } from "../api/schema";
import { problem, request } from "../api/client";
import { listensLocally } from "../api/localOrigin";
import { useResource } from "../api/resource";
import {
  Banner, Button, ConfirmDialog, DataTable, Dialog, EmptyState, Pill, Skeleton, Stack, Text, Timestamp, useToast,
} from "../design-system";
import { networkUrl } from "./NetworkSettings";
import { useReportFreshness } from "./pageFreshness";
import { Pairing } from "./Pairing";

type Device = components["schemas"]["PairedDevice"];

/**
 * Pair a device: the QR code and link, or, while the panel listens on this machine only, how to open it to the LAN.
 * No code is made while other devices could not use it, so the one condition shows as one banner.
 */
function PairDialog({ onClose }: { onClose: () => void }) {
  const network = useResource<components["schemas"]["NetworkSettings"]>(networkUrl, { interval: 0, failure: "Could not read the network settings." });
  const localOnly = network.data ? listensLocally(network.data.currentListen) : false;
  // Access has no LAN switch while a startup option sets the address; a saved LAN setting only needs a restart.
  const howToOpen = network.data?.startupOverride
    ? "A startup option (-listen) sets the address, so Access settings cannot change it. Restart the control center with -listen city to use the Access setting, then allow LAN access there."
    : network.data && !listensLocally(network.data.nextListen)
      ? "LAN access is saved for the next start: restart the control center first."
      : "Allow LAN access and restart the control center first.";
  return <Dialog open title="Pair a device" onClose={onClose}>
    <Stack>
      {localOnly ? <Banner tone="wait" action={<Button size="sm" href="#/settings/access" onClick={onClose}>Open Access settings</Button>}>
        The panel listens on this machine only, so other devices cannot open a pairing link. {howToOpen}
      </Banner> : network.data || network.error ? <>
        <Text variant="muted">Open the link or scan the code on the other device before it expires. The device is listed here once it pairs.</Text>
        <Pairing />
      </> : <Skeleton label="Reading network settings" variant="line" lines={2} />}
    </Stack>
  </Dialog>;
}

/** Settings › Devices: paired devices in a table, each with Revoke behind a confirmation. */
export function Devices({ pairing, onPairClose }: { pairing: boolean; onPairClose: () => void }) {
  const toast = useToast();
  const devices = useResource<{ devices: Device[] }>("/api/v1/devices", { failure: "Could not list paired devices." });
  useReportFreshness([devices], "devices could not be read");
  const [revoking, setRevoking] = useState<Device>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  async function revoke(device: Device) {
    setBusy(true);
    setError(undefined);
    try {
      await request(`/api/v1/devices/${encodeURIComponent(device.id)}`, { method: "DELETE" }, "Could not revoke the device.");
      if (device.current) {
        window.location.reload();
        return;
      }
      toast.show("ok", `Revoked ${device.name}. It must pair again to reach the panel.`);
      setRevoking(undefined);
      devices.refresh();
    } catch (e) {
      setError(problem(e, "Could not revoke the device."));
    } finally {
      setBusy(false);
    }
  }
  const list = devices.data?.devices;
  return <Stack>
    {devices.error && !list && <Banner tone="bad" detail={devices.error.detail}
      action={<Button size="sm" onClick={devices.refresh}>Retry</Button>}>{devices.error.message}</Banner>}
    {list?.length === 0
      ? <EmptyState title="No paired devices" icon="more">Devices appear here after they open a pairing link. Choose Pair a device to make one.</EmptyState>
      : (list || !devices.error) && <DataTable label="Paired devices" density="compact" loading={!list}
        rows={list ?? []} defaultSort={{ key: "pairedAt", direction: "descending" }} columns={[
          { key: "name", label: "Name", sortable: true, render: d => <Stack gap={1}>
            <Text as="span">{d.name}</Text>
            {d.current && <Pill tone="ok">This device</Pill>}
          </Stack> },
          { key: "pairedAt", label: "Paired", sortable: true, render: d => <Timestamp value={d.pairedAt} /> },
          { key: "lastSeen", label: "Last seen", sortable: true, render: d => d.lastSeen ? <Timestamp value={d.lastSeen} /> : "Never" },
          { key: "actions", label: "Actions", render: d => <Button size="sm" tone="danger" onClick={() => { setError(undefined); setRevoking(d); }}>Revoke…</Button> },
        ]} />}
    {revoking && <ConfirmDialog open tone="danger" title="Revoke device?" confirmLabel="Revoke device" loading={busy}
      onCancel={() => { if (!busy) setRevoking(undefined); }} onConfirm={() => void revoke(revoking)}>
      <Stack>
        <Text>{revoking.current
          ? `Revoke ${revoking.name}? This is the device you are using: this page loses access at once.`
          : `Revoke ${revoking.name}? It loses access at once and must pair again.`}</Text>
        {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
      </Stack>
    </ConfirmDialog>}
    {pairing && <PairDialog onClose={() => { onPairClose(); devices.refresh(); }} />}
  </Stack>;
}
