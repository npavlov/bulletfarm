import { setAutomationEnabled } from "../api/automations";
import { problem } from "../api/client";
import type { ToastApi } from "../design-system";
import { automationTitle, type AutomationTarget } from "./automationWords";

/** Disables at once and says so in a toast; a failure stays as a toast with its detail. */
export async function disableAutomation(target: AutomationTarget, toast: ToastApi): Promise<boolean> {
  try {
    await setAutomationEnabled(target.kind, target.order.name, false);
    toast.show("ok", `${automationTitle(target)} disabled.`);
    return true;
  } catch (e) {
    const { message, detail } = problem(e, "Could not disable the automation.");
    toast.show("bad", `Could not disable ${automationTitle(target)}. ${message}`, { detail });
    return false;
  }
}
