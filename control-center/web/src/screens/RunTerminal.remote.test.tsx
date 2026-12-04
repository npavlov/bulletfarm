// @vitest-environment-options {"url":"http://192.0.2.20:7788/"}
import { render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { RunTerminal } from "./RunTerminal";

it("explains host-only access without loading runs or rendering a launch control", () => {
  const request = vi.spyOn(globalThis, "fetch");
  try {
    render(<RunTerminal id="demo-42" />);
    expect(screen.getByText(/open the panel on the host/i)).toBeInTheDocument();
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(request).not.toHaveBeenCalled();
  } finally {
    request.mockRestore();
  }
});
