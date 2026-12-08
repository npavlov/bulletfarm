import { useId, type ReactNode } from "react";
import { Disclosure } from "./Disclosure";
import { EmptyState } from "./EmptyState";
import { formatNumber } from "./internal";
import { KeyValue, type KeyValueItem } from "./KeyValue";
import { Pill } from "./Pill";
import { PixelIcon } from "./PixelIcon";
import styles from "./PlanView.module.css";
import { toneWords, type StateTone } from "./types";

/** How many hands the architect engages, or one agent for the whole spec. */
export type PlanCrew = { kind: "hands"; count: number } | { kind: "single" };

export interface PlanUnit {
  /** "u1". Other units name it in their `needs`. */
  id: string;
  /** What the unit delivers: "Magic-link endpoint". */
  title: string;
  /** The part of the rig it may write: "api/auth", or the plan's list of paths and globs. */
  surface?: string | readonly string[];
  /** What must be true when the unit is done, one sentence each. */
  acceptance?: readonly string[];
  /** Additional observable protection criteria for a Security unit. */
  securityAcceptance?: readonly string[];
  /** The fixed implementation specialist selected by the Architect. */
  role?: string;
  /** Whether an independent Tester checks this unit's feature-local behavior. */
  tester?: boolean;
  /** Ids of the units that must finish first. Empty or absent: it starts first. */
  needs?: readonly string[];
  /** Only once the run is going. Default "idle" when a status is given. */
  tone?: StateTone;
  /** The state in words, once the run is going: "running", "passed". */
  status?: string;
}

export interface PlanSkip {
  /** What the architect judged unnecessary: "Database migration". */
  what: string;
  /** Why: "The token table already has an expiry column." */
  why: string;
}

export interface PlanViewProps {
  crew: PlanCrew;
  /** The token budget for the run. */
  budget?: number;
  /** The architect's summary of the approach, a sentence or two. */
  summary?: string;
  /** In plan order. Units that can run side by side show it through `needs`. */
  units: readonly PlanUnit[];
  /** What was judged unnecessary, and why. */
  notNeeded?: readonly PlanSkip[];
  /** "Approve plan", "Send back". With no units, the empty state's action. */
  actions?: ReactNode;
  /**
   * `full` (default) lists every criterion and what was not needed. `summary`
   * is for a decision: per unit its specialist, Tester, how many paths and how
   * many criteria; what was not needed closed behind a disclosure.
   */
  density?: "full" | "summary";
  /**
   * `shown` (default): the plan's own "Plan" heading. `none` when a heading
   * around it already names the plan, such as the "Work plan" section of a
   * design document; the section is then named "Plan" for assistive technology.
   */
  heading?: "shown" | "none";
}

function plural(count: number, one: string, many = `${one}s`): string {
  return `${count} ${count === 1 ? one : many}`;
}

function surfaceWords(surface: PlanUnit["surface"], density: "full" | "summary"): string | undefined {
  if (surface === undefined) return undefined;
  if (typeof surface === "string") return surface || undefined;
  if (surface.length === 0) return undefined;
  return density === "summary" ? plural(surface.length, "path") : surface.join(", ");
}

/** "Architect + 3 hands" or "1 hand, whole spec". */
function crewWords(crew: PlanCrew): string {
  if (crew.kind === "single") return "1 hand, whole spec";
  return `Architect + ${crew.count} ${crew.count === 1 ? "hand" : "hands"}`;
}

/** The plan at the end of the architect's design.md: crew, budget, units in order, and what was not needed. In full, or as a summary for a decision. */
export function PlanView({ crew, budget, summary, units, notNeeded, actions, density = "full", heading = "shown" }: PlanViewProps) {
  const titleId = useId();
  const unitsId = useId();
  const skipId = useId();

  if (units.length === 0) {
    return (
      <section aria-label="Plan">
        <EmptyState title="NO PLAN YET" icon="architect" headingLevel={3} action={actions}>
          The architect has not written the design yet.
        </EmptyState>
      </section>
    );
  }

  const facts: KeyValueItem[] = [{ label: "Crew", value: crewWords(crew) }];
  if (budget !== undefined) facts.push({ label: "Budget", value: `${formatNumber(budget)} tok`, data: true });
  facts.push({ label: "Units", value: String(units.length), data: true });

  return (
    <section className={styles.plan} {...(heading === "none" ? { "aria-label": "Plan" } : { "aria-labelledby": titleId })} data-density={density}>
      {heading === "none" ? null : (
        <header className={styles.head}>
          <PixelIcon name="architect" size="md" />
          <h3 id={titleId} className={styles.title}>
            Plan
          </h3>
        </header>
      )}
      <KeyValue items={facts} />
      {summary ? <p className={styles.summary}>{summary}</p> : null}

      <div className={styles.section}>
        <h4 id={unitsId} className={styles.subtitle}>
          Units
        </h4>
        <ol className={styles.units} aria-labelledby={unitsId}>
          {units.map((unit) => {
            const tone = unit.tone ?? (unit.status ? "idle" : undefined);
            const status = unit.status ?? (unit.tone ? toneWords[unit.tone] : undefined);
            const needs = unit.needs && unit.needs.length > 0 ? `needs ${unit.needs.join(", ")}` : "starts first";
            const assignment = [
              unit.role ? `${unit.role[0]?.toUpperCase()}${unit.role.slice(1)} Hand` : undefined,
              unit.tester === undefined ? undefined : unit.tester ? "independent Tester" : "no independent Tester",
              surfaceWords(unit.surface, density),
              needs,
            ].filter(Boolean).join(" · ");
            const security = unit.securityAcceptance?.length ?? 0;
            const criteria = [
              plural(unit.acceptance?.length ?? 0, "acceptance criterion", "acceptance criteria"),
              security > 0 ? plural(security, "security criterion", "security criteria") : undefined,
            ].filter(Boolean).join(" · ");
            return (
              <li key={unit.id} className={styles.unit}>
                <span className={styles.unitId}>{unit.id}</span>
                <div className={styles.unitBody}>
                  <div className={styles.unitHead}>
                    <span className={styles.unitTitle}>{unit.title}</span>
                    {tone && status ? <Pill tone={tone}>{status}</Pill> : null}
                  </div>
                  <p className={styles.unitMeta}>{assignment}</p>
                  {density === "summary" ? <p className={styles.unitMeta}>{criteria}</p> : null}
                  {density === "full" && unit.acceptance && unit.acceptance.length > 0 ? (
                    <ul className={styles.acceptance} aria-label={`Acceptance for ${unit.id}`}>
                      {unit.acceptance.map((line) => (
                        <li key={line}>{line}</li>
                      ))}
                    </ul>
                  ) : null}
                  {density === "full" && unit.securityAcceptance && unit.securityAcceptance.length > 0 ? (
                    <ul className={styles.acceptance} aria-label={`Security acceptance for ${unit.id}`}>
                      {unit.securityAcceptance.map((line) => (
                        <li key={line}>{line}</li>
                      ))}
                    </ul>
                  ) : null}
                </div>
              </li>
            );
          })}
        </ol>
      </div>

      {notNeeded && notNeeded.length > 0 && density === "summary" ? (
        <Disclosure summary={`Not needed (${notNeeded.length})`}>
          <ul className={styles.skips} aria-label="Not needed">
            {notNeeded.map((skip) => (
              <li key={skip.what} className={styles.skip}>
                <span className={styles.skipWhat}>{skip.what}</span>
                <span className={styles.skipWhy}>{skip.why}</span>
              </li>
            ))}
          </ul>
        </Disclosure>
      ) : null}
      {notNeeded && notNeeded.length > 0 && density === "full" ? (
        <div className={styles.section}>
          <h4 id={skipId} className={styles.subtitle}>
            Not needed
          </h4>
          <ul className={styles.skips} aria-labelledby={skipId}>
            {notNeeded.map((skip) => (
              <li key={skip.what} className={styles.skip}>
                <span className={styles.skipWhat}>{skip.what}</span>
                <span className={styles.skipWhy}>{skip.why}</span>
              </li>
            ))}
          </ul>
        </div>
      ) : null}

      {actions ? <div className={styles.actions}>{actions}</div> : null}
    </section>
  );
}
