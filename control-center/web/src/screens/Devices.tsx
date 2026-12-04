import { useEffect, useState } from "react";
import { Banner, Button, DeviceRow, EmptyState, Loader, Panel } from "../design-system";
import type { components } from "../api/schema";

type Device = components["schemas"]["PairedDevice"];

export function Devices() {
  const [devices, setDevices] = useState<Device[]>();
  const [error, setError] = useState("");
  const [reload, setReload] = useState(0);
  useEffect(() => {
    const request = new AbortController();
    async function load() {
      setError("");
      try {
        const response = await fetch("/api/v1/devices", { signal: request.signal });
        if (!response.ok) throw new Error("Could not list paired devices.");
        const body = await response.json();
        if (!request.signal.aborted) setDevices(body.devices);
      } catch {
        if (!request.signal.aborted) setError("Could not list paired devices.");
      }
    }
    void load();
    return () => request.abort();
  }, [reload]);

  async function revoke(device: Device) {
    setError("");
    try {
      const response = await fetch(`/api/v1/devices/${encodeURIComponent(device.id)}`, { method: "DELETE" });
      if (!response.ok) throw new Error("Could not revoke the device.");
      if (device.current) {
        window.location.reload();
      } else {
        setReload((previous) => previous + 1);
      }
    } catch {
      setError("Could not revoke the device. Refresh the list and try again.");
      throw new Error("Could not revoke the device.");
    }
  }

  return <Panel title="Paired devices" actions={<Button size="sm" onClick={() => setReload((previous) => previous + 1)}>Refresh</Button>}>
    {error && <Banner tone="bad">{error}</Banner>}
    {!devices && !error && <Loader label="Reading paired devices" />}
    {devices?.length === 0 && <EmptyState title="NO PAIRED DEVICES" headingLevel={3}>Devices appear here after you open a pairing link.</EmptyState>}
    {devices?.map((device) => <DeviceRow key={device.id} name={device.name}
      pairedAt={new Date(device.pairedAt).toLocaleString()}
      lastSeen={device.lastSeen ? new Date(device.lastSeen).toLocaleString() : undefined}
      current={device.current} onRevoke={() => revoke(device)} />)}
  </Panel>;
}
