import type { PlanSkip, PlanUnit, PlanViewProps } from "../design-system";

export interface ParsedDesign {
  document: string;
  plan?: PlanViewProps;
  planError?: string;
  /** The plan block as written, for a raw view beside the rendered plan. */
  planSource?: string;
}

const finalPlan = /\n?```bulletfarm-plan[\t ]*\n([\s\S]*?)\n```[\t\s]*$/;

function strings(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((item): item is string => typeof item === "string") : [];
}

/** Separate the architect's prose from its validated, machine-readable work plan. */
export function parseDesign(source: string): ParsedDesign {
  const match = finalPlan.exec(source);
  if (!match) return { document: source };
  try {
    const raw: unknown = JSON.parse(match[1] ?? "");
    if (!raw || typeof raw !== "object" || !Array.isArray((raw as { units?: unknown }).units)) {
      throw new Error("The plan has no units array.");
    }
    const value = raw as {
      schema?: unknown;
      crew?: unknown;
      token_budget?: unknown;
      units: unknown[];
      not_needed?: unknown;
    };
    const units: PlanUnit[] = value.units.map((entry, index) => {
      if (!entry || typeof entry !== "object") throw new Error(`Unit ${index + 1} is not an object.`);
      const unit = entry as Record<string, unknown>;
      if (typeof unit.id !== "string" || typeof unit.title !== "string") {
        throw new Error(`Unit ${index + 1} has no id or title.`);
      }
      const surface = strings(unit.surface);
      return {
        id: unit.id,
        title: unit.title,
        surface: surface.length > 0 ? surface : undefined,
        acceptance: strings(unit.acceptance),
        securityAcceptance: strings(unit.security_acceptance),
        needs: strings(unit.needs),
        role: typeof unit.role === "string" ? unit.role : undefined,
        tester: typeof unit.tester === "boolean" ? unit.tester : undefined,
      };
    });
    const notNeeded: PlanSkip[] = Array.isArray(value.not_needed)
      ? value.not_needed.flatMap(entry => {
        if (!entry || typeof entry !== "object") return [];
        const skip = entry as Record<string, unknown>;
        return typeof skip.work === "string" && typeof skip.reason === "string"
          ? [{ what: skip.work, why: skip.reason }]
          : [];
      })
      : [];
    const crew = value.schema === 1 && typeof value.crew === "number" && Number.isFinite(value.crew)
      ? Math.max(0, Math.trunc(value.crew))
      : units.length;
    const plan: PlanViewProps = {
      crew: { kind: "hands", count: crew },
      units,
      notNeeded,
      ...(typeof value.token_budget === "number" && Number.isFinite(value.token_budget)
        ? { budget: value.token_budget }
        : {}),
    };
    return { document: source.slice(0, match.index).trimEnd(), plan, planSource: match[1] ?? "" };
  } catch (error) {
    return {
      document: source,
      planError: `The work plan could not be rendered: ${error instanceof Error ? error.message : "invalid plan"}`,
    };
  }
}
