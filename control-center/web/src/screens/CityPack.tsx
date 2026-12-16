import { useState } from "react";
import { json, problem, requestJSON, type Problem } from "../api/client";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import {
  Banner, Button, ConfirmDialog, KeyValue, Mono, Panel, Pill, Row, Skeleton, Stack, Text, useToast,
} from "../design-system";
import { plural } from "./format";
import { cityPackWord } from "./vocabulary";

type CityPackRead = components["schemas"]["CityPack"];
type CityUpgrade = components["schemas"]["CityUpgrade"];

const packPath = "/api/v1/city/pack";
const failure = "Could not read the city's pack.";

const explanations: Record<CityPackRead["packState"], string> = {
  current: "The city names the path that stays valid when Bullet Farm is upgraded. After an upgrade, move it once more to load the new version and check it.",
  pinned: "The city names one version's own directory: it does not follow upgrades, and stops working when an upgrade removes that directory.",
  missing: "The version the city names was removed, so Gas City cannot load the city. Move it to the installed version.",
  none: "The city names no Bullet Farm pack, so it has no agents.",
};

/** A version with the path it was read from. */
function Version({ version, path }: { version: string; path: string }) {
  return <Row gap={2}><span>{version || "Unknown version"}</span><Mono>{path || "—"}</Mono></Row>;
}

/** Confirms the move. With runs in flight it names them and what they lose, and confirming accepts that. */
function UpgradeDialog({ pack, onClose, onMoved }: { pack: CityPackRead; onClose(): void; onMoved(pack: CityPackRead): void }) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Problem>();
  const active = pack.activeRuns.length > 0;
  async function move() {
    setBusy(true);
    setError(undefined);
    try {
      const result = await requestJSON<CityUpgrade>(packPath, json("POST", { force: active }), "Could not move the city.");
      const failed = result.checks.map(check => `${check.name}: ${check.detail}${check.fix ? ` Fix: ${check.fix}` : ""}`);
      toast.show(result.ready ? "ok" : "bad", result.ready
        ? "The city uses the installed Bullet Farm, and preflight passed."
        : `The city uses the installed Bullet Farm, but ${plural(failed.length, "preflight check")} failed.`,
      { detail: [...failed, ...result.changes, ...result.next.map(step => `Next: ${step}`)].join("\n") });
      onMoved(result.pack);
      onClose();
    } catch (e) {
      setError(problem(e, "Could not move the city."));
    } finally {
      setBusy(false);
    }
  }
  return <ConfirmDialog open title="Move the city to the installed Bullet Farm?" confirmLabel={active ? "Move city anyway" : "Move city"}
    tone={active ? "danger" : "regular"} loading={busy} onCancel={() => { if (!busy) onClose(); }} onConfirm={() => void move()}>
    <Stack>
      <Text>Points the city and the gates of its runs at {pack.installedVersion} (<Mono>{pack.installed}</Mono>), reloads the city if it
        runs, and runs preflight, which can take a few minutes.</Text>
      {active && <Banner tone="wait">In flight: {pack.activeRuns.join(", ")}. Changing the pack restarts their agents, which loses the
        attempt they are on, and can fail a gate that is checking work. Cancel and let them finish, or abort them, to avoid that.</Banner>}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </ConfirmDialog>;
}

/** Health › Readiness: the pack the city runs next to the installed one, and the move after an upgrade. */
export function CityPack({ onMoved }: { onMoved(): void }) {
  const pack = useResource<CityPackRead>(packPath, { interval: 0, failure });
  const [moving, setMoving] = useState(false);
  const read = pack.data;
  const state = read && cityPackWord(read.packState);
  return <Panel title="Bullet Farm version" actions={read && <Button size="sm" onClick={() => setMoving(true)}>Move to installed version…</Button>}>
    {!read || !state ? (pack.error
      ? <Banner tone="bad" detail={pack.error.detail} action={<Button size="sm" onClick={pack.refresh}>Retry</Button>}>{pack.error.message}</Banner>
      : <Skeleton label="Loading the city's pack" rows={2} />)
      : <Stack>
        <KeyValue items={[
          { label: "State", value: <Pill tone={state.tone}>{state.word}</Pill> },
          { label: "This city", value: <Version version={read.version} path={read.source} /> },
          { label: "Installed", value: <Version version={read.installedVersion} path={read.installed} /> },
        ]} />
        <Text variant="small">{explanations[read.packState]}</Text>
      </Stack>}
    {moving && read && <UpgradeDialog pack={read} onClose={() => setMoving(false)} onMoved={moved => { pack.setData(() => moved); onMoved(); }} />}
  </Panel>;
}
