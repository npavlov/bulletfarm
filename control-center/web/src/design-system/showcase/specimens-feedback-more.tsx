/*
 * Specimens for Tooltip, Skeleton and LogView, in the states they can be in.
 * Example data only: an invented storefront project.
 */
import { useEffect, useState } from "react";
import { Button } from "../Button";
import { IconButton } from "../IconButton";
import { Stack } from "../Stack";
import { Row } from "../Row";
import { LogView } from "../LogView";
import { Skeleton } from "../Skeleton";
import { Tooltip } from "../Tooltip";
import type { Specimen } from "./specimens";

const gateOutput = [
  "$ make test",
  "ok   storefront/cart        0.41s",
  "ok   storefront/catalog     0.37s",
  "--- FAIL: TestCheckoutAppliesCoupon (0.02s)",
  "    checkout_test.go:88: total = 41.50, want 39.00",
  "FAIL storefront/checkout    0.58s",
  "ok   storefront/search      0.22s",
  "error: 1 package failed",
];

const longLine =
  "warning: storefront/web/src/components/ProductGallery/ProductGalleryCarouselThumbnailStrip.tsx uses a deprecated prop 'autoPlayIntervalMilliseconds'; rename it to 'interval'";

const streamSource = [
  "resolving dependencies",
  "compiling storefront/cart",
  "compiling storefront/catalog",
  "compiling storefront/checkout",
  "running 128 tests",
  "ok   storefront/cart        0.41s",
  "ok   storefront/catalog     0.37s",
  "ok   storefront/checkout    0.58s",
  "linting 214 files",
  "no lint findings",
];

/** Appends a line every 800 ms while it is mounted, so following and "Jump to latest" can be tried. */
function StreamingLog() {
  const [lines, setLines] = useState<string[]>(["$ make check"]);
  useEffect(() => {
    const timer = setInterval(() => {
      setLines((all) => [...all, streamSource[(all.length - 1) % streamSource.length] ?? ""]);
    }, 800);
    return () => clearInterval(timer);
  }, []);
  return <LogView label="Gate output, attempt 2" lines={lines} maxLines={8} streaming />;
}

export const feedbackMoreSpecimens: Specimen[] = [
  {
    name: "Tooltip",
    note: "Shows on hover after a short delay and at once on keyboard focus; Escape, blur and mouse leave hide it. Describes its trigger, never the only place the information lives.",
    render: () => (
      <Row>
        <Tooltip content="Copies the run id to the clipboard">
          <IconButton label="Copy run id" icon="copy" />
        </Tooltip>
        <Tooltip content="Runs the failed gate again on the same tier" placement="bottom">
          <Button size="sm">Retry gate</Button>
        </Tooltip>
        <Tooltip content="A longer description wraps at the column width so the tooltip never runs off a narrow screen.">
          <Button tone="ghost">Long description</Button>
        </Tooltip>
      </Row>
    ),
  },
  {
    name: "Skeleton",
    note: "Placeholders for lists that load: line, card (a RunCard row) and table. A busy status named by its label; the shapes pulse in steps and stay still under reduced motion.",
    render: () => (
      <Stack>
        <Skeleton label="Loading the spec" lines={4} />
        <Skeleton label="Loading runs" variant="card" rows={2} />
        <Skeleton label="Loading token usage" variant="table" rows={3} columns={4} />
      </Stack>
    ),
  },
  {
    name: "LogView",
    note: "Streaming text in a sunken well. Follows new lines while at the bottom; scroll up and \"Jump to latest\" appears. Error lines carry a hidden \"error:\" word as well as the colour. Quiet for screen readers unless live.",
    render: () => (
      <Stack>
        <StreamingLog />
        <LogView label="Gate output, attempt 1" lines={gateOutput} />
        <LogView label="Lint output, wrapped" lines={[longLine, ...gateOutput.slice(0, 3)]} wrap lineNumbers={false} />
        <LogView label="Lint output, scrolls sideways" lines={[longLine]} />
        <LogView label="Build output" lines={[]} empty="No output yet." streaming />
      </Stack>
    ),
  },
];
