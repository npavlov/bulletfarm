import { screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { expect, it } from "vitest";
import { renderWithToasts as render } from "../test/render";
import { RunSettings } from "./RunSettings";
import { readDefaultRunMode, RUN_MODE_STORAGE_KEY } from "./runPreferences";

it("remembers the default design approval mode on this device", async () => {
  const user = userEvent.setup();
  const first = render(<RunSettings />);
  expect(screen.getByRole("radio", { name: "Manual" })).toBeChecked();
  await user.click(screen.getByRole("radio", { name: "Automatic" }));
  expect(readDefaultRunMode()).toBe("automatic");
  expect(window.localStorage.getItem(RUN_MODE_STORAGE_KEY)).toBe("automatic");
  expect(screen.getByText(/default to automatic design approval/)).toBeVisible();
  first.unmount();
  render(<RunSettings />);
  expect(screen.getByRole("radio", { name: "Automatic" })).toBeChecked();
});

it("uses Manual when no valid preference is stored", () => {
  window.localStorage.setItem(RUN_MODE_STORAGE_KEY, "unexpected");
  render(<RunSettings />);
  expect(screen.getByRole("radio", { name: "Manual" })).toBeChecked();
});
