/*
 * The tabs of each area, in order, with their labels. A tab's id is the
 * second part of its address: #/health/maintenance.
 */
export type AutomationsTab = "rules" | "history" | "schedule";
export type GuzzolineTab = "spend" | "formulas" | "budgets" | "prices";
export type HealthTab = "storage" | "maintenance" | "readiness";
export type SettingsTab = "access" | "devices" | "preferences" | "project" | "rigs";

export const automationsTabLabels: Record<AutomationsTab, string> = { rules: "Rules", history: "History", schedule: "Schedule" };
export const guzzolineTabLabels: Record<GuzzolineTab, string> = { spend: "Spend", formulas: "Formulas", budgets: "Budgets", prices: "Prices" };
export const healthTabLabels: Record<HealthTab, string> = { storage: "Storage", maintenance: "Maintenance", readiness: "Readiness" };
export const settingsTabLabels: Record<SettingsTab, string> = { access: "Access", devices: "Devices", preferences: "Preferences", project: "Project", rigs: "Rigs" };

/** The tab named by the second part of an area's path, when it is one of that area's tabs. */
export function tabOf<T extends string>(path: string, labels: Record<T, string>): T | undefined {
  const tab = path.split("/")[1] ?? "";
  return Object.prototype.hasOwnProperty.call(labels, tab) ? tab as T : undefined;
}
