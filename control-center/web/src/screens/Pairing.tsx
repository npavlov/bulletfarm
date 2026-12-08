import { useCallback, useEffect, useRef, useState } from "react";
import type { components } from "../api/schema";
import { problem, requestJSON } from "../api/client";
import { Banner, Button, PairDevice, Skeleton } from "../design-system";

/** Issues a one-time pairing code as soon as it opens, and a new one on request. */
export function Pairing() {
  const [invite, setInvite] = useState<components["schemas"]["PairingInvitation"]>();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const issued = useRef(false);

  const issue = useCallback(async () => {
    setPending(true);
    setError(undefined);
    try {
      setInvite(await requestJSON("/api/v1/pairings", { method: "POST" }, "Could not make a pairing code."));
    } catch (e) {
      setError(problem(e, "Could not make a pairing code."));
    } finally {
      setPending(false);
    }
  }, []);

  useEffect(() => {
    if (issued.current) return;
    issued.current = true;
    void issue();
  }, [issue]);

  if (error) return <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={() => void issue()}>Try again</Button>}>{error.message}</Banner>;
  if (!invite) return <Skeleton label="Making a pairing code" variant="card" rows={1} />;
  return <PairDevice code={invite.code} link={invite.link} expiresAt={Date.parse(invite.expiresAt)} modules={invite.modules} onRenew={issue} renewing={pending} />;
}
