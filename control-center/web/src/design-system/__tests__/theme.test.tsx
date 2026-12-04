import { act, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import { expectNoA11yViolations } from "../../test/a11y";
import { ThemeToggle } from "..";
import { THEME_STORAGE_KEY, initialTheme } from "../theme";

function mockSystem(prefersLight: boolean) {
  window.matchMedia = vi.fn((query: string) => ({
    matches: prefersLight && query.includes("light"),
    media: query,
    onchange: null,
    addEventListener: vi.fn(),
    removeEventListener: vi.fn(),
    addListener: vi.fn(),
    removeListener: vi.fn(),
    dispatchEvent: vi.fn(),
  })) as unknown as typeof window.matchMedia;
}

afterEach(() => {
  vi.restoreAllMocks();
  mockSystem(false);
});

describe("ThemeToggle", () => {
  it("follows the system on first visit", () => {
    mockSystem(true);
    expect(initialTheme()).toBe("light");
    mockSystem(false);
    expect(initialTheme()).toBe("dark");
  });

  it("prefers the remembered choice over the system", () => {
    mockSystem(true);
    window.localStorage.setItem(THEME_STORAGE_KEY, "dark");
    expect(initialTheme()).toBe("dark");
  });

  it("sets data-theme on the root and remembers the choice", async () => {
    document.documentElement.setAttribute("data-theme", "dark");
    render(<ThemeToggle />);
    const night = screen.getByRole("radio", { name: "Night" });
    const day = screen.getByRole("radio", { name: "Day" });
    expect(night).toBeChecked();

    await userEvent.click(day);
    expect(document.documentElement).toHaveAttribute("data-theme", "light");
    expect(window.localStorage.getItem(THEME_STORAGE_KEY)).toBe("light");
    expect(day).toBeChecked();
  });

  it("is keyboard operable", async () => {
    document.documentElement.setAttribute("data-theme", "dark");
    render(<ThemeToggle />);
    await userEvent.tab();
    expect(screen.getByRole("radio", { name: "Night" })).toHaveFocus();
    await userEvent.keyboard("{ArrowRight}");
    expect(screen.getByRole("radio", { name: "Day" })).toHaveFocus();
    expect(document.documentElement).toHaveAttribute("data-theme", "light");
  });

  it("still works when storage throws", async () => {
    vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new Error("blocked");
    });
    vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => {
      throw new Error("blocked");
    });
    expect(initialTheme()).toBe("dark");
    render(<ThemeToggle />);
    await userEvent.click(screen.getByRole("radio", { name: "Day" }));
    expect(document.documentElement).toHaveAttribute("data-theme", "light");
  });

  it("follows changes made elsewhere", async () => {
    document.documentElement.setAttribute("data-theme", "dark");
    render(<ThemeToggle />);
    act(() => document.documentElement.setAttribute("data-theme", "light"));
    await waitFor(() => expect(screen.getByRole("radio", { name: "Day" })).toBeChecked());
  });

  it("has no accessibility violations", async () => {
    const { container } = render(<ThemeToggle />);
    await expectNoA11yViolations(container);
  });
});
