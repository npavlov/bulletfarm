/*
 * Specimens for the content components: Markdown, Disclosure and Diff.
 * Invented example data only.
 */
import { Diff } from "../Diff";
import { Disclosure } from "../Disclosure";
import { Markdown } from "../Markdown";
import { Mono } from "../Mono";
import { Stack } from "../Stack";
import type { Specimen } from "./specimens";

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
    note: "Secondary detail behind a summary line: closed, and open from the start. Never what a decision depends on.",
    render: () => (
      <Stack>
        <Disclosure summary="The plan as written (JSON)">
          <Mono variant="block" label="bulletfarm-plan">{'{"schema": 2, "token_budget": 24000, "units": []}'}</Mono>
        </Disclosure>
        <Disclosure summary="What sent revision 1 back" defaultOpen>
          <Markdown source="Acceptance 3 needs a database the unit cannot start. Make it checkable in the unit worktree." />
        </Disclosure>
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
      </Stack>
    ),
  },
];
