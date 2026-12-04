import axe from "axe-core";
import { expect } from "vitest";

/**
 * Runs axe over a rendered tree and fails with a readable list of violations.
 * Colour contrast is off here: jsdom computes no styles. Contrast is checked
 * over the token pairs of both themes in tokens.test.ts instead.
 */
export async function expectNoA11yViolations(container: Element): Promise<void> {
  const result = await axe.run(container, {
    rules: { "color-contrast": { enabled: false } },
  });
  const messages = result.violations.map(
    (v) => `${v.id}: ${v.help}\n  ${v.nodes.map((n) => n.html).join("\n  ")}`,
  );
  expect(messages, messages.join("\n\n")).toEqual([]);
}
