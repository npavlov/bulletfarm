/*
 * Product pieces in the states they can be in: the plan, pairing and paired
 * devices. Example data only.
 */
import { useState } from "react";
import { Banner } from "../Banner";
import { Button } from "../Button";
import { DesignDecision } from "../DesignDecision";
import { DeviceRow } from "../DeviceRow";
import { PairDevice } from "../PairDevice";
import { PlanView, type PlanUnit } from "../PlanView";
import { Stack } from "../Stack";
import type { Specimen } from "./specimens";

/**
 * A QR-looking 25 × 25 matrix (the size of a version 2 code): finder patterns
 * in three corners, timing lines, one alignment pattern, and pseudo-random
 * data from a fixed seed. It scans as nothing; the server encodes real ones.
 */
function fakeQr(seed: number): boolean[][] {
  const size = 25;
  const dark = new Set<number>();
  const reserved = new Set<number>();
  const put = (r: number, c: number, on: boolean) => {
    if (r < 0 || c < 0 || r >= size || c >= size) return;
    reserved.add(r * size + c);
    if (on) dark.add(r * size + c);
  };

  // Finder patterns with their light separators: top left, top right, bottom left.
  for (const [top, left] of [
    [0, 0],
    [0, size - 7],
    [size - 7, 0],
  ] as const) {
    for (let y = -1; y <= 7; y += 1) {
      for (let x = -1; x <= 7; x += 1) {
        const ring = Math.max(Math.abs(y - 3), Math.abs(x - 3));
        put(top + y, left + x, ring === 3 || ring <= 1);
      }
    }
  }

  // Timing lines between the finders.
  for (let i = 8; i < size - 8; i += 1) {
    put(6, i, i % 2 === 0);
    put(i, 6, i % 2 === 0);
  }

  // The alignment pattern of a version 2 code.
  for (let y = -2; y <= 2; y += 1) {
    for (let x = -2; x <= 2; x += 1) put(18 + y, 18 + x, Math.max(Math.abs(y), Math.abs(x)) !== 1);
  }

  // Data: a fixed linear congruential sequence.
  let state = seed;
  for (let i = 0; i < size * size; i += 1) {
    if (reserved.has(i)) continue;
    state = (Math.imul(state, 1103515245) + 12345) & 0x7fffffff;
    if ((state >> 16) % 2 === 0) dark.add(i);
  }

  return Array.from({ length: size }, (_, r) => Array.from({ length: size }, (_, c) => dark.has(r * size + c)));
}

const qrLive = fakeQr(413);
const qrRenewed = fakeQr(414);

const apiUnit: PlanUnit = {
  id: "u1",
  title: "Magic-link endpoint",
  surface: "api/auth",
  acceptance: ["POST /auth/link sends one email per request", "A link works once and expires after 15 minutes"],
};

const screenUnit: PlanUnit = {
  id: "u2",
  title: "Sign-in screen asks for an email only",
  surface: "web/sign-in",
  acceptance: ["The password field is gone", "The screen says where the link was sent"],
};

const testUnit: PlanUnit = {
  id: "u3",
  title: "End-to-end test of the whole sign-in",
  surface: "tests/e2e",
  needs: ["u1", "u2"],
  acceptance: ["Signs in through a captured email in the test mailbox"],
};

const handsUnits = [apiUnit, screenUnit, testUnit];

const runningUnits: PlanUnit[] = [
  { ...apiUnit, tone: "ok", status: "passed" },
  { ...screenUnit, tone: "wait", status: "running" },
  { ...testUnit, tone: "idle", status: "queued" },
];

function PlanSpecimen() {
  return (
    <Stack gap={4}>
      <PlanView
        crew={{ kind: "hands", count: 3 }}
        budget={240000}
        summary="Replace passwords with a one-time email link. The API and the screen are independent; the test waits for both."
        units={handsUnits}
        notNeeded={[
          { what: "Database migration", why: "The tokens table already has an expiry column." },
          { what: "A new email provider", why: "The existing mailer sends transactional mail already." },
        ]}
        actions={
          <>
            <Button tone="primary">Approve plan</Button>
            <Button>Send back</Button>
          </>
        }
      />
      <PlanView
        crew={{ kind: "hands", count: 3 }}
        budget={240000}
        density="summary"
        units={[
          { ...apiUnit, role: "security", tester: true, surface: ["api/auth/**", "tests/auth/link"], securityAcceptance: ["A used link is refused"] },
          { ...screenUnit, role: "frontend", tester: false },
          { ...testUnit, role: "fullstack", tester: true },
        ]}
        notNeeded={[{ what: "Database migration", why: "The tokens table already has an expiry column." }]}
      />
      <PlanView crew={{ kind: "hands", count: 3 }} budget={240000} units={runningUnits} />
      <PlanView
        crew={{ kind: "single" }}
        budget={60000}
        units={[
          {
            id: "u1",
            title: "Export invoices as CSV from the billing page",
            surface: "billing/export",
            acceptance: ["The file opens in a spreadsheet with one row per invoice"],
          },
        ]}
        notNeeded={[{ what: "Background job", why: "A year of invoices exports in under a second." }]}
      />
      <PlanView crew={{ kind: "single" }} units={[]} />
    </Stack>
  );
}

function PairLive({ seconds }: { seconds: number }) {
  const [expiresAt] = useState(() => Date.now() + seconds * 1000);
  return <PairDevice modules={qrLive} link="https://farm.example.net/pair#K7Q49X" code="K7Q49X" expiresAt={expiresAt} />;
}

function PairExpired() {
  const [expiresAt, setExpiresAt] = useState(() => Date.now() - 1000);
  const [renewing, setRenewing] = useState(false);
  const [renewed, setRenewed] = useState(false);
  function renew() {
    setRenewing(true);
    setTimeout(() => {
      setRenewing(false);
      setRenewed(true);
      setExpiresAt(Date.now() + 5 * 60 * 1000);
    }, 800);
  }
  return (
    <PairDevice
      modules={renewed ? qrRenewed : qrLive}
      link={renewed ? "https://farm.example.net/pair#M2R8TW" : "https://farm.example.net/pair#K7Q49X"}
      code={renewed ? "M2R8TW" : "K7Q49X"}
      expiresAt={expiresAt}
      onRenew={renew}
      renewing={renewing}
    />
  );
}

function DeviceSpecimen() {
  return (
    <Stack>
      <DeviceRow name="Pixel phone" pairedAt="2 Dec, 14:10" lastSeen="just now" address="192.0.2.14" current onRevoke={() => undefined} />
      <DeviceRow
        name="Work laptop"
        pairedAt="28 Nov, 09:42"
        lastSeen="3 Dec, 18:05"
        address="198.51.100.7"
        onRevoke={() => new Promise<void>((resolve) => setTimeout(resolve, 800))}
      />
      <DeviceRow
        name="Old tablet in the kitchen that nobody has used since the summer"
        pairedAt="14 Jul, 20:31"
        revoking
        onRevoke={() => undefined}
      />
    </Stack>
  );
}

const decisionPlan = {
  crew: { kind: "hands", count: 2 } as const,
  budget: 320000,
  units: [
    { ...apiUnit, role: "security", tester: true, surface: ["api/auth/**", "tests/auth/link"], securityAcceptance: ["A used link is refused"] },
    { ...screenUnit, role: "frontend", tester: false, needs: ["u1"] },
  ],
  notNeeded: [{ what: "Database migration", why: "The tokens table already has an expiry column." }],
};

function DecisionSpecimen() {
  return (
    <Stack gap={5}>
      <DesignDecision
        summary="Replace passwords with a one-time email link. The API issues and checks the link; the screen asks for an email only."
        openQuestions={"1. **The test mailbox is shared with another project. Confirm it can be used before approving.**\n   Without it the end-to-end check cannot run."}
        openQuestionCount={1}
        review={{ verdict: "Passed", tone: "ok", scope: "Covers this revision · 3f9a01c2", summary: "Unit ownership, dependencies and every criterion can be checked in the unit worktrees." }}
        returned={{ title: "What sent revision 1 back", body: "Acceptance 3 of u1 needs a mail server the unit cannot start. Make it checkable in the unit worktree." }}
        revision={{ title: "Revision 2", changes: "- u1's third criterion is now checked with the fake mailer.", note: "Earlier revisions are not stored, so a line-by-line comparison is not available." }}
        plan={decisionPlan}
      />
      <DesignDecision
        openQuestionCount={0}
        review={{ verdict: "In review", tone: "wait", scope: "An independent reviewer is checking this revision." }}
        planProblem={<Banner tone="bad">The work plan could not be rendered: Unit 2 has no id or title.</Banner>}
      />
    </Stack>
  );
}

export const productSpecimens: Specimen[] = [
  {
    name: "PlanView",
    note: "The plan from the architect's design.md: crew, budget, units in order with what each needs, and what was not needed. Approving, the summary density for a decision, running with statuses, single agent, and not written yet.",
    render: () => <PlanSpecimen />,
  },
  {
    name: "DesignDecision",
    note: "Above a design awaiting approval: open questions called out first, what changes, the review with returned findings, the revision and the plan in brief. Below: no open questions, review running, a plan that could not be read.",
    render: () => <DecisionSpecimen />,
  },
  {
    name: "PairDevice",
    note: "QR code, link with copy, and the one-time code counting down. Live, in its last minute, and expired with New code.",
    render: () => (
      <Stack gap={4}>
        <PairLive seconds={272} />
        <PairLive seconds={45} />
        <PairExpired />
      </Stack>
    ),
  },
  {
    name: "DeviceRow",
    note: "A paired device with Revoke behind a confirmation. This device, another device, and one being revoked.",
    render: () => <DeviceSpecimen />,
  },
];
