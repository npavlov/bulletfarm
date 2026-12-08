/*
 * Specimens for the shell pieces: Disclosure and ErrorBoundary, and the
 * technical details on Banner and Toast. Example data only: an invented city.
 */
import { useState } from "react";
import { Banner } from "../Banner";
import { Button } from "../Button";
import { Disclosure } from "../Disclosure";
import { ErrorBoundary } from "../ErrorBoundary";
import { Mono } from "../Mono";
import { Stack } from "../Stack";
import { Text } from "../Text";
import { Toast } from "../Toast";
import type { Specimen } from "./specimens";

const gcOutput = "gc bulletfarm order list: command_failed: exit status 1\nstore unavailable: dial unix /tmp/example-city/.gc/bd.sock: connect: no such file or directory";

function Breaks({ broken }: { broken: boolean }) {
  if (broken) throw new Error("Cannot read properties of undefined (reading 'orders')");
  return <Text>The Rules table renders here.</Text>;
}

function BoundaryDemo() {
  const [broken, setBroken] = useState(false);
  return (
    <Stack gap={2}>
      <ErrorBoundary view="Rules" resetKey={broken ? "broken" : "ok"}>
        <Breaks broken={broken} />
      </ErrorBoundary>
      <Button size="sm" onClick={() => setBroken((value) => !value)}>
        {broken ? "Mend the view" : "Break the view"}
      </Button>
    </Stack>
  );
}

export const shellSpecimens: Specimen[] = [
  {
    name: "Disclosure",
    note: "Closed and open. Technical details under an error, wizard limits, the CLI equivalent of an action.",
    render: () => (
      <Stack gap={2}>
        <Disclosure summary="CLI equivalent">
          <Mono variant="block" label="Command">bulletfarm order enable review-widgets</Mono>
        </Disclosure>
        <Disclosure summary="Limits" defaultOpen>
          <Text variant="muted">Up to 5 reviews per check, 2 at a time, 20 inline comments each.</Text>
        </Disclosure>
        <Banner tone="bad" detail={gcOutput}>Gas City could not be read.</Banner>
        <Toast tone="bad" detail={gcOutput} onDismiss={() => undefined}>
          Could not enable Code Review for acme/widgets.
        </Toast>
      </Stack>
    ),
  },
  {
    name: "ErrorBoundary",
    note: "A crashed tab shows View failed with Reload view; the shell stays alive. Break the view to see it.",
    render: () => <BoundaryDemo />,
  },
];
