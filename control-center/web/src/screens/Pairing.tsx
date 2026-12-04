import { useState } from "react";
import type { components } from "../api/schema";
import { Banner, Button, PairDevice } from "../design-system";

export function Pairing() {
  const [invite, setInvite] = useState<components["schemas"]["PairingInvitation"]>();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");

  async function issue() {
    setPending(true);
    setError("");
    try {
      const response = await fetch("/api/v1/pairings", { method: "POST" });
      const body = await response.json();
      if (!response.ok) throw new Error(body.message || "Could not make a pairing code.");
      setInvite(body);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not reach the control center.");
    } finally {
      setPending(false);
    }
  }

  return <>
    {error && <Banner tone="bad">{error}</Banner>}
    {invite
      ? <PairDevice code={invite.code} link={invite.link} expiresAt={Date.parse(invite.expiresAt)} modules={invite.modules} onRenew={issue} renewing={pending} />
      : <Button tone="primary" loading={pending} onClick={issue}>Pair a device</Button>}
  </>;
}
