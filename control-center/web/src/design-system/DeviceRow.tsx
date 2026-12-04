import { useState } from "react";
import { Button } from "./Button";
import { ConfirmDialog } from "./ConfirmDialog";
import styles from "./DeviceRow.module.css";
import { Pill } from "./Pill";

export interface DeviceRowProps {
  /** What the device is called: "Pixel phone", "Work laptop". */
  name: string;
  /** When it was paired, shown as given: "2 Dec, 14:10". */
  pairedAt: string;
  /** When it last reached the control center, shown as given. */
  lastSeen?: string;
  /** The address it last came from, in the data face: "192.0.2.14". */
  address?: string;
  /** The device this page is open on. Revoking it warns that this page loses access too. */
  current?: boolean;
  /**
   * Revokes the device. A returned promise keeps the dialog open and busy until
   * it settles; it closes when the promise resolves and stays open if it rejects.
   */
  onRevoke: () => void | Promise<void>;
  /** The revoke is running. */
  revoking?: boolean;
}

/** A paired device in a list, with Revoke behind a confirmation. The list itself lives in the screen. */
export function DeviceRow({ name, pairedAt, lastSeen, address, current = false, onRevoke, revoking = false }: DeviceRowProps) {
  const [confirming, setConfirming] = useState(false);
  const [pending, setPending] = useState(false);
  const busy = revoking || pending;

  async function confirm() {
    const result = onRevoke();
    if (!(result instanceof Promise)) {
      setConfirming(false);
      return;
    }
    setPending(true);
    try {
      await result;
      setConfirming(false);
    } catch {
      // The screen reports the failure; the dialog stays open to try again.
    } finally {
      setPending(false);
    }
  }

  const when = [`Paired ${pairedAt}`, lastSeen ? `last seen ${lastSeen}` : undefined].filter(Boolean).join(" · ");

  return (
    <article className={styles.row} aria-label={current ? `${name}, this device` : name}>
      <div className={styles.main}>
        <div className={styles.head}>
          <h3 className={styles.name}>{name}</h3>
          {current ? <Pill tone="idle">this device</Pill> : null}
        </div>
        <p className={styles.meta}>
          {when}
          {address ? (
            <>
              {" · "}
              <span className={styles.address}>{address}</span>
            </>
          ) : null}
        </p>
      </div>
      <Button tone="danger" size="sm" loading={busy} onClick={() => setConfirming(true)}>
        Revoke
      </Button>
      <ConfirmDialog
        open={confirming}
        tone="danger"
        title="REVOKE DEVICE?"
        confirmLabel="Revoke device"
        loading={busy}
        onConfirm={() => void confirm()}
        onCancel={() => setConfirming(false)}
      >
        {current ? "This is the device you are using now. " : ""}
        {name} loses access at once. Pair it again to bring it back.
      </ConfirmDialog>
    </article>
  );
}
