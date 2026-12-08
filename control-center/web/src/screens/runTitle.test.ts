import { expect, it } from "vitest";
import { runTitle } from "./runWords";

it("drops a feature's type prefix but keeps a QA run apart from the feature it tests", () => {
  expect(runTitle({ id: "demo-xsr", title: "Feature: csv-export", kind: "feature" })).toBe("csv-export");
  expect(runTitle({ id: "demo-slr", title: "Manual QA: csv-export", kind: "qa" })).toBe("QA of csv-export");
  expect(runTitle({ id: "demo-slr", title: "AI Manual QA: csv-export", kind: "qa" })).toBe("QA of csv-export");
  // A QA title the server wrote without a type prefix is shown as written.
  expect(runTitle({ id: "qa-one", title: "Exercise export", kind: "qa" })).toBe("Exercise export");
  expect(runTitle({ id: "qa-two", title: "", kind: "qa" })).toBe("qa-two");
});
