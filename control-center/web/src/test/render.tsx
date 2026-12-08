import { render, type RenderOptions } from "@testing-library/react";
import type { ReactElement } from "react";
import { ToastProvider } from "../design-system";

/** Renders a screen the way the app mounts it: under the one ToastProvider. */
export function renderWithToasts(ui: ReactElement, options?: RenderOptions) {
  return render(ui, { wrapper: ToastProvider, ...options });
}
