import { useState } from "react";
import type { components } from "../api/schema";
import { json, problem, requestJSON } from "../api/client";
import { useResource } from "../api/resource";
import {
  Banner, Button, DataTable, Dialog, ErrorBoundary, PageHeader, Stack, TabPanel, Tabs, Text, TextField, useToast,
} from "../design-system";
import { navigate } from "../routes";
import { guzzolineTabLabels, type GuzzolineTab } from "./areaTabs";
import { Budgets } from "./Budgets";
import { FormulaUsage } from "./FormulaUsage";
import { usePageFreshness, useReportFreshness } from "./pageFreshness";
import { useCloseOnViewChange } from "./pageTitle";
import { Spend } from "./Spend";

type Price = components["schemas"]["ModelPrice"];

const blank: Price = { model: "", input: "", output: "", cacheRead: "", cacheWrite: "" };
const rates = [
  { key: "input", label: "Input" }, { key: "output", label: "Output" },
  { key: "cacheRead", label: "Cache read" }, { key: "cacheWrite", label: "Cache write" },
] as const;
const decimalRate = /^(0|[1-9][0-9]{0,5})(\.[0-9]{1,6})?$/;

/** Adds or edits one model's rates. Saving re-costs recorded usage, and the primary button says so. */
function PriceDialog({ price, onClose, onSaved }: { price?: Price; onClose: () => void; onSaved: (price: Price) => void }) {
  const toast = useToast();
  const [edit, setEdit] = useState<Price>(price ?? blank);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const complete = Object.values(edit).every(value => value.trim());
  // The server's rule, checked as the person types: each rate below 1,000,000 USD with up to six decimal places.
  const rateError = (value: string) => value.trim() && !decimalRate.test(value.trim())
    ? "Enter a nonnegative amount below 1000000 with up to six decimal places, such as 3.25." : undefined;
  const valid = complete && rates.every(rate => !rateError(edit[rate.key]));
  async function save() {
    setBusy(true);
    setError(undefined);
    try {
      const saved = await requestJSON<Price>("/api/v1/prices", json("PUT", edit), "Could not save the price.");
      toast.show("ok", `Price for ${saved.model} saved; recorded usage is re-costed.`);
      onSaved(saved);
    } catch (e) {
      setError(problem(e, "Could not save the price."));
      setBusy(false);
    }
  }
  return <Dialog open title={price ? "Edit price" : "Add price"} onClose={onClose} dismissible={!busy}
    actions={<>
      <Button disabled={busy} onClick={onClose}>Cancel</Button>
      <Button tone="primary" loading={busy} disabled={!valid} onClick={() => void save()}>Save price and re-cost history</Button>
    </>}>
    <Stack>
      <Text variant="muted">USD per million tokens, as decimals with up to six places.</Text>
      <TextField label="Model" value={edit.model} readOnly={Boolean(price)} data disabled={busy}
        onChange={model => setEdit(p => ({ ...p, model }))} placeholder="provider/model-name" />
      {rates.map(rate => <TextField key={rate.key} label={rate.label} value={edit[rate.key]} data disabled={busy}
        onChange={value => setEdit(p => ({ ...p, [rate.key]: value }))} placeholder="0.00" error={rateError(edit[rate.key])} />)}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </Dialog>;
}

/** Guzzoline › Prices: each model's rates; Add price in the header, Edit per row. */
function Prices({ adding, onAddClose }: { adding: boolean; onAddClose: () => void }) {
  const prices = useResource<Price[]>("/api/v1/prices", { interval: 0, failure: "Could not read prices." });
  useReportFreshness([prices], "prices could not be read");
  const [editing, setEditing] = useState<Price>();
  const saved = (price: Price) => {
    prices.setData(current => [...(current ?? []).filter(p => p.model !== price.model), price].sort((a, b) => a.model.localeCompare(b.model)));
    setEditing(undefined);
    onAddClose();
  };
  return <Stack>
    {prices.error && !prices.data && <Banner tone="bad" detail={prices.error.detail}
      action={<Button size="sm" onClick={prices.refresh}>Retry</Button>}>{prices.error.message}</Banner>}
    {(prices.data || !prices.error) && <DataTable label="Model prices, USD per million tokens" density="compact" loading={!prices.data}
      columns={[
        { key: "model", label: "Model", sortable: true }, ...rates.map(rate => ({ key: rate.key, label: rate.label, numeric: true })),
        { key: "edit", label: "Actions", render: (p: Price & { id: string }) => <Button size="sm" onClick={() => setEditing(p)}>Edit</Button> },
      ]}
      rows={(prices.data ?? []).map(p => ({ ...p, id: p.model }))}
      empty="No prices yet. Add a model's rates to cost its recorded tokens." />}
    {(adding || editing) && <PriceDialog price={editing} onClose={() => { setEditing(undefined); onAddClose(); }} onSaved={saved} />}
  </Stack>;
}

/** Guzzoline: Spend, Formulas, Budgets and Prices, each at its own address. */
export function Guzzoline({ tab, query }: { tab: GuzzolineTab; query: string }) {
  const { freshness, Provider, report } = usePageFreshness();
  const [dialog, setDialog] = useState<"limits" | "price">();
  useCloseOnViewChange(tab, () => setDialog(undefined));
  const panelId = (id: GuzzolineTab) => `guzzoline-${id}-panel`;
  const action = tab === "budgets" ? <Button tone="primary" onClick={() => setDialog("limits")}>Edit limits</Button>
    : tab === "prices" ? <Button tone="primary" icon="plus" onClick={() => setDialog("price")}>Add price</Button> : undefined;
  return <Stack gap={5}>
    <PageHeader title="Guzzoline" freshness={freshness} actions={action} />
    <Tabs label="Guzzoline views" value={tab} panelId={panelId} onChange={next => { setDialog(undefined); navigate("guzzoline/" + next); }}
      items={(Object.keys(guzzolineTabLabels) as GuzzolineTab[]).map(id => ({ id, label: guzzolineTabLabels[id] }))} />
    <TabPanel id={panelId(tab)}>
      <Provider value={report}>
        <ErrorBoundary view={guzzolineTabLabels[tab]} resetKey={tab}>
          {tab === "spend" && <Spend query={query} />}
          {tab === "formulas" && <FormulaUsage />}
          {tab === "budgets" && <Budgets editing={dialog === "limits"} onEditClose={() => setDialog(undefined)} />}
          {tab === "prices" && <Prices adding={dialog === "price"} onAddClose={() => setDialog(undefined)} />}
        </ErrorBoundary>
      </Provider>
    </TabPanel>
  </Stack>;
}
