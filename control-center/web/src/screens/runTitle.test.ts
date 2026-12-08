import { expect, it } from "vitest";
import { runTitle } from "./runWords";

it("drops a feature's type prefix but keeps a QA run apart from the feature it tests", () => {
  expect(runTitle({ id: "demo-xsr", title: "Feature: csv-export", kind: "feature" })).toBe("csv-export");
  expect(runTitle({ id: "demo-slr", title: "Manual QA: csv-export", kind: "qa" })).toBe("QA of csv-export");
  expect(runTitle({ id: "demo-slr", title: "AI Manual QA: csv-export", kind: "qa" })).toBe("QA of csv-export");
  // The pack's own QA title repeats the feature's title, prefix and all.
  expect(runTitle({ id: "demo-slr", title: "Manual QA: Feature: csv-export", kind: "qa" })).toBe("QA of csv-export");
  // A QA title the server wrote without a type prefix is shown as written.
  expect(runTitle({ id: "qa-one", title: "Exercise export", kind: "qa" })).toBe("Exercise export");
  expect(runTitle({ id: "qa-two", title: "", kind: "qa" })).toBe("qa-two");
});

it("names a Code Review run by its change, one way whoever started it", () => {
  expect(runTitle({ id: "r1", title: "Code Review example-org/widgets #9", kind: "review" })).toBe("example-org/widgets #9");
  expect(runTitle({ id: "r2", title: "example-org/widgets#12", kind: "review" })).toBe("example-org/widgets #12");
  expect(runTitle({ id: "r3", title: "Code Review: example-org/widgets !4", kind: "review" })).toBe("example-org/widgets !4");
  expect(runTitle({ id: "r4", title: "Review the export", kind: "review" })).toBe("Review the export");
});
