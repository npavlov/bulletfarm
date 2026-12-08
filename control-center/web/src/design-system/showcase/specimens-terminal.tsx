/*
 * Specimens for TerminalView: attached, connecting and disconnected.
 * Example data only: an invented storefront project. No program is attached;
 * the attached specimen echoes what is typed.
 */
import { useEffect, useRef, useState } from "react";
import { Button } from "../Button";
import { Stack } from "../Stack";
import { TerminalView, type TerminalViewHandle } from "../TerminalView";
import type { Specimen } from "./specimens";

const transcript = [
  "\x1b[33m~/work/shop-12/run\x1b[0m (bulletfarm/run-shop-12) $ git status --short",
  " M web/src/cart/Coupon.tsx",
  "?? web/src/cart/Coupon.test.tsx",
  "\x1b[33m~/work/shop-12/run\x1b[0m (bulletfarm/run-shop-12) $ ",
].join("\r\n");

function AttachedDemo() {
  const view = useRef<TerminalViewHandle>(null);
  useEffect(() => {
    view.current?.write(transcript);
  }, []);
  return (
    <TerminalView
      ref={view}
      label="Terminal for run shop-12"
      state="connected"
      detail="bulletfarm-shop-12-4f0c2a9e81d3"
      onInput={(data) => view.current?.write(data)}
    />
  );
}

function DisconnectedDemo() {
  const [state, setState] = useState<"disconnected" | "connecting">("disconnected");
  return (
    <TerminalView
      label="Terminal for run shop-9"
      state={state}
      detail="bulletfarm-shop-9-a17be0c55d42"
      actions={
        <Button size="sm" tone="secondary" loading={state === "connecting"} onClick={() => setState("connecting")}>
          Reconnect
        </Button>
      }
    />
  );
}

export const terminalSpecimens: Specimen[] = [
  {
    name: "TerminalView",
    note: "A run's tmux session in the browser: attached (type to see the echo), and disconnected with Reconnect. Dark in both themes.",
    render: () => (
      <Stack>
        <AttachedDemo />
        <DisconnectedDemo />
      </Stack>
    ),
  },
];
