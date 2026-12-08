/*
 * Specimens for the content components: Markdown, Disclosure, Diff and ChangeTree.
 * Invented example data only.
 */
import { useState } from "react";
import { ChangeTree } from "../ChangeTree";
import type { ChangeTreeFile } from "../changeTreeModel";
import { Checkbox } from "../Checkbox";
import { Diff } from "../Diff";
import { Disclosure } from "../Disclosure";
import { IconButton } from "../IconButton";
import { Markdown } from "../Markdown";
import { Mono } from "../Mono";
import { Pill } from "../Pill";
import { Row } from "../Row";
import { Stack } from "../Stack";
import { Switch } from "../Switch";
import type { Specimen } from "./specimens";
import { inlineDisclosureExamples } from "./specimens-shell";

const spec = `# Gift cards at checkout

Shoppers of **acme/storefront** can pay with a gift card, in full or in part.
The balance is checked when the code is entered and *again* when the order is
placed, so a card spent elsewhere in the meantime is caught.

> Out of scope: selling gift cards. That is a later spec.

## Acceptance

1. A valid code shows its balance and how much of the order it covers.
2. An unknown or empty code says so, without saying which.
3. Paying in part leaves the rest for the card on file.
   - The split is shown on the order summary.
   - Refunds go back to the gift card first.

See the [payments guide](https://example.com/payments) and the
[order flow](docs/order-flow.md). Raw HTML such as <b>this</b> stays text.

---

## Plan

Written by the architect. Three units, three hands, on the cheap tier.

| Unit | Scope | Hands | Est. tokens |
|:-----|:------|:-----:|------------:|
| api | \`POST /gift-cards/check\`, balance hold | 1 | 60,000 |
| web | Code field, split on the summary | 1 | 45,000 |
| tests | End-to-end path, refunds | 1 | 30,000 |

### Tasks

- [x] Add the \`gift_card_holds\` table
- [x] Check endpoint with rate limiting
- [ ] Code field and summary split
- [ ] Refund order: gift card first

### Gate

\`\`\`sh
make lint && make test
\`\`\`
`;

/** A design long enough to want contents and collapsing. */
const design = `# Design: gift cards at checkout

## Summary

Checkout accepts a gift card code. The order service holds the balance when
the code is entered and spends it when the order is placed.

## Current behaviour

| Layer | File | Today |
|---|---|---|
| Route | \`api/checkout/routes.ts\` | \`POST /checkout\` takes a card on file only. |
| Rules | \`api/checkout/total.ts\` | The total is the subtotal plus shipping. |

## Changes by file

### 1. \`api/checkout/total.ts\`

The total subtracts the held gift card amount, never below zero. A card
spent elsewhere between entry and placing the order is caught by the second
check, which answers \`409 balance_changed\`.

\`\`\`ts
const giftCard = Math.min(cart.giftCard?.balance ?? 0, before);
\`\`\`

### 2. \`api/gift-cards/check.ts\`

A new endpoint checks a code and returns its balance. It is rate limited per
shopper: five attempts a minute, then \`429\`.

### 3. \`web/checkout/CodeField.tsx\`

The field shows the balance and how much of the order it covers.

## Open questions

1. Should a partly spent card show its remaining balance after the order?
`;

const modified = `diff --git a/src/checkout/total.ts b/src/checkout/total.ts
index 4f2a91c..b7d03e8 100644
--- a/src/checkout/total.ts
+++ b/src/checkout/total.ts
@@ -12,9 +12,14 @@ export function orderTotal(cart: Cart): Total {
   const subtotal = sum(cart.lines.map((line) => line.price * line.quantity));
   const shipping = shippingFor(cart);
-  const due = subtotal + shipping;
-  return { subtotal, shipping, due };
+  const before = subtotal + shipping;
+  const giftCard = Math.min(cart.giftCard?.balance ?? 0, before);
+  const due = before - giftCard;
+  return { subtotal, shipping, giftCard, due };
 }

+// A gift card never covers more than the order: the rest stays on the card.
+export const coversInFull = (total: Total) => total.due === 0;
+
 export function formatTotal(total: Total): string {
   return formatMoney(total.due);
 }
@@ -40,2 +45,2 @@ function shippingFor(cart: Cart): number {
-  return cart.express ? 900 : 450;
+  return cart.express ? 950 : 450;
 }
\\ No newline at end of file
`;

const added = `diff --git a/src/checkout/giftCard.ts b/src/checkout/giftCard.ts
new file mode 100644
index 0000000..e1c3a77
--- /dev/null
+++ b/src/checkout/giftCard.ts
@@ -0,0 +1,6 @@
+export interface GiftCard {
+  code: string;
+  balance: number;
+}
+
+export const isUsable = (card: GiftCard) => card.balance > 0;
`;

const renamed = `diff --git a/src/checkout/summary.tsx b/src/checkout/OrderSummary.tsx
similarity index 92%
rename from src/checkout/summary.tsx
rename to src/checkout/OrderSummary.tsx
index 81aa0b2..3c4d9e1 100644
--- a/src/checkout/summary.tsx
+++ b/src/checkout/OrderSummary.tsx
@@ -1,3 +1,3 @@
-export function Summary({ total }: Props) {
+export function OrderSummary({ total }: Props) {
   return <SummaryTable total={total} />;
 }
`;

/** Two changes far apart in one file, and the same file with every unchanged line: what a full-context read returns. */
const shipping = `@@ -3,3 +3,3 @@ export function shippingFor(cart: Cart): number {
 const base = 450;
-const express = 900;
+const express = 950;
 const free = 10000;
@@ -40,3 +40,4 @@ export function shippingFor(cart: Cart): number {
 if (cart.subtotal >= free) return 0;
+if (cart.giftCard) return base;
 return cart.express ? express : base;
 }
`;
const shippingFull = `@@ -1,44 +1,45 @@
${Array.from({ length: 44 }, (_, i) =>
  i === 3 ? "-const express = 900;\n+const express = 950;" : i === 40 ? "+if (cart.giftCard) return base;\n return cart.express ? express : base;" : ` // shipping rule ${i + 1}`,
).join("\n")}
`;

const changedFiles: ChangeTreeFile[] = [
  { id: "specs/gift-cards/design.md", path: "specs/gift-cards/design.md", status: "added", added: 120, removed: 0, scope: "untracked" },
  { id: "specs/gift-cards/questions.md", path: "specs/gift-cards/questions.md", status: "added", added: 23, removed: 0, viewed: true },
  { id: "src/checkout/total.ts", path: "src/checkout/total.ts", status: "modified", added: 8, removed: 3, scope: "uncommitted" },
  { id: "src/checkout/giftCard.ts", path: "src/checkout/giftCard.ts", status: "added", added: 6, removed: 0, viewed: true },
  { id: "src/checkout/OrderSummary.tsx", path: "src/checkout/OrderSummary.tsx", oldPath: "src/checkout/summary.tsx", status: "renamed", added: 1, removed: 1, changedSinceViewed: true },
  { id: "src/legacy/coupons.ts", path: "src/legacy/coupons.ts", status: "deleted", added: 0, removed: 2 },
  { id: "public/gift-card.png", path: "public/gift-card.png", status: "modified", binary: true },
];

function ChangeTreeDemo({ groupBy }: { groupBy: "folder" | "flat" }) {
  const [selected, setSelected] = useState("src/checkout/total.ts");
  return (
    <ChangeTree
      label={groupBy === "folder" ? "Changed files by folder" : "Changed files by path"}
      files={changedFiles}
      groupBy={groupBy}
      pinned={{ label: "specs/gift-cards", prefix: "specs/gift-cards" }}
      selectedId={selected}
      onSelect={setSelected}
    />
  );
}

function DiffViewerDemo() {
  const [wrap, setWrap] = useState(false);
  const [viewed, setViewed] = useState(false);
  const [context, setContext] = useState<string>();
  return (
    <Diff
      path="src/checkout/shipping.ts"
      patch={shipping}
      scope="uncommitted"
      wrap={wrap}
      targetLines={{ side: "new", from: 41 }}
      onLineSelect={() => undefined}
      contextPatch={context}
      onRequestContext={() => setContext(shippingFull)}
      actions={
        <>
          <IconButton icon="copy" size="sm" tone="ghost" label="Copy path" />
          <Switch label="Wrap" checked={wrap} onChange={setWrap} />
          <Checkbox label="Viewed" checked={viewed} onChange={setViewed} />
        </>
      }
    />
  );
}

export const contentSpecimens: Specimen[] = [
  {
    name: "Markdown",
    note: "A spec and the plan written into it. Headings shift under the page's own (# is h2); code and tables scroll sideways inside themselves; tasks are boxes with words, not controls; raw HTML and unsafe links stay text.",
    render: () => (
      <Stack gap={5}>
        <Markdown source={spec} label="Spec: gift cards at checkout" />
        <Markdown source={design} label="Design: gift cards at checkout" toc collapsible />
      </Stack>
    ),
  },
  {
    name: "Disclosure",
    note: "Secondary detail behind a summary line. Box: closed, and open from the start. Inline: technical details, limits and the CLI equivalent, also under a Banner and a Toast. Never what a decision depends on.",
    render: () => (
      <Stack>
        <Disclosure summary="The plan as written (JSON)">
          <Mono variant="block" label="bulletfarm-plan">{'{"schema": 2, "token_budget": 24000, "units": []}'}</Mono>
        </Disclosure>
        <Disclosure summary="What sent revision 1 back" defaultOpen>
          <Markdown source="Acceptance 3 needs a database the unit cannot start. Make it checkable in the unit worktree." />
        </Disclosure>
        {inlineDisclosureExamples()}
      </Stack>
    ),
  },
  {
    name: "Diff",
    note: "One file's changes. Status as a word, counts read out as words, signs carry the meaning and the backgrounds repeat it. Large diffs start collapsed; binary files show a message.",
    render: () => (
      <Stack>
        <Diff path="src/checkout/total.ts" patch={modified} />
        <Diff path="src/checkout/giftCard.ts" status="added" patch={added} />
        <Diff path="src/checkout/OrderSummary.tsx" oldPath="src/checkout/summary.tsx" status="renamed" patch={renamed} />
        <Diff path="public/gift-card.png" status="added" patch="" binary />
        <Diff path="src/legacy/coupons.ts" status="deleted" patch={"@@ -1,2 +0,0 @@\n-export const coupons = [];\n-export default coupons;\n"} defaultCollapsed />
        <DiffViewerDemo />
      </Stack>
    ),
  },
  {
    name: "ChangeTree",
    note: "A run's changed files, to move between diffs. Folder mode compresses single-child folders and totals them, the spec folder pinned first; flat mode lists paths. Status as a letter with its word, counts, a dot for not committed, a check for viewed and ↻ for changed since viewed. Arrows move, Left and Right fold, Enter opens.",
    render: () => (
      <Stack>
        <Row gap={2}>
          <Pill tone="ok" form="letter">added</Pill>
          <Pill tone="idle" form="letter">modified</Pill>
          <Pill tone="bad" form="letter">deleted</Pill>
          <Pill tone="idle" form="letter">renamed</Pill>
          <Pill tone="idle" form="letter">binary</Pill>
        </Row>
        <ChangeTreeDemo groupBy="folder" />
        <ChangeTreeDemo groupBy="flat" />
      </Stack>
    ),
  },
];
