import { useState } from "react";
import type { components } from "../api/schema";
import { json, problem, requestJSON } from "../api/client";
import { useResource } from "../api/resource";
import {
  Banner, Button, Checkbox, DataTable, Dialog, ErrorBoundary, Link, PageHeader, Panel, Row, Stack, TabPanel, Tabs, Text, TextField, useToast,
} from "../design-system";
import { navigate } from "../routes";
import { guzzolineTabLabels, type GuzzolineTab } from "./areaTabs";
import { Budgets } from "./Budgets";
import { FormulaUsage } from "./FormulaUsage";
import { usePageFreshness, useReportFreshness } from "./pageFreshness";
import { useCloseOnViewChange } from "./pageTitle";
import { Spend } from "./Spend";

type Price = components["schemas"]["ModelPrice"];
type Published = components["schemas"]["PublishedPrices"];

const blank: Price = { model: "", input: "", output: "", cacheRead: "", cacheWrite: "" };
const rates = [
  { key: "input", label: "Input" }, { key: "output", label: "Output" },
  { key: "cacheRead", label: "Cache read" }, { key: "cacheWrite", label: "Cache write" },
  { key: "cacheWrite1h", label: "Cache write, 1 hour" },
] as const;
const decimalRate = /^(0|[1-9][0-9]{0,5})(\.[0-9]{1,6})?$/;

/** Adds or edits one model's rates. Saving re-costs recorded usage, and the primary button says so. */
function PriceDialog({ price, onClose, onSaved }: { price?: Price; onClose: () => void; onSaved: (price: Price) => void }) {
  const toast = useToast();
  const [edit, setEdit] = useState<Price>(price ?? blank);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  const value = (key: (typeof rates)[number]["key"]) => edit[key] ?? "";
  // Only a vendor that charges one-hour cache writes differently has that rate.
  const complete = Boolean(edit.model.trim()) && rates.every(rate => rate.key === "cacheWrite1h" || value(rate.key).trim());
  // The server's rule, checked as the person types: each rate below 1,000,000 USD with up to six decimal places.
  const rateError = (rate: string) => rate.trim() && !decimalRate.test(rate.trim())
    ? "Enter a nonnegative amount below 1000000 with up to six decimal places, such as 3.25." : undefined;
  const valid = complete && rates.every(rate => !rateError(value(rate.key)));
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
      {rates.map(rate => <TextField key={rate.key} label={rate.label} value={value(rate.key)} data disabled={busy}
        hint={rate.key === "cacheWrite1h" ? "Optional: when one-hour cache writes cost more than others." : undefined}
        onChange={next => setEdit(p => ({ ...p, [rate.key]: next }))} placeholder="0.00" error={rateError(value(rate.key))} />)}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </Dialog>;
}

/** Saves published prices the operator picked. A model with rates of its own is not picked at first. */
function PublishedDialog({ offer, onClose, onSaved }: { offer: Published["models"]; onClose: () => void; onSaved: (prices: Price[]) => void }) {
  const toast = useToast();
  const [picked, setPicked] = useState(() => offer.filter(item => item.priceState === "missing").map(item => item.price.model));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ message: string; detail?: string }>();
  async function save() {
    setBusy(true);
    setError(undefined);
    try {
      const saved = await requestJSON<Price[]>("/api/v1/prices/published", json("POST", { models: picked }), "Could not save the prices.");
      toast.show("ok", `Prices for ${saved.map(price => price.model).join(", ")} saved; recorded usage is re-costed.`);
      onSaved(saved);
    } catch (e) {
      setError(problem(e, "Could not save the prices."));
      setBusy(false);
    }
  }
  return <Dialog open title="Use published prices" size="lg" onClose={onClose} dismissible={!busy} actions={<>
    <Button disabled={busy} onClick={onClose}>Cancel</Button>
    <Button tone="primary" loading={busy} disabled={picked.length === 0} onClick={() => void save()}>Save prices and re-cost history</Button>
  </>}>
    <Stack>
      <Text variant="muted">Compare them with the source before you save: a vendor can change its prices, and yours may differ by contract.</Text>
      {offer.map(({ price, priceState }) => <Checkbox key={price.model} label={price.model} disabled={busy} checked={picked.includes(price.model)}
        hint={`${rates.filter(rate => price[rate.key]).map(rate => `${rate.label} ${price[rate.key]}`).join(" · ")}${priceState === "different" ? " · Replaces the rates you have now" : ""}`}
        onChange={on => setPicked(models => on ? [...models, price.model] : models.filter(model => model !== price.model))} />)}
      {error && <Banner tone="bad" focusOnChange detail={error.detail}>{error.message}</Banner>}
    </Stack>
  </Dialog>;
}

/** Guzzoline › Prices: each model's rates; Add price in the header, Edit per row. */
function Prices({ adding, onAddClose }: { adding: boolean; onAddClose: () => void }) {
  const prices = useResource<Price[]>("/api/v1/prices", { interval: 0, failure: "Could not read prices." });
  useReportFreshness([prices], "prices could not be read");
  // An offer only: the city's own prices are complete without it, so a failure to read it is no banner.
  const published = useResource<Published>("/api/v1/prices/published", { interval: 0, failure: "Could not read the published prices." });
  const [editing, setEditing] = useState<Price>();
  const [confirming, setConfirming] = useState(false);
  const offer = published.data?.models.filter(item => item.priceState !== "saved") ?? [];
  const source = offer[0]?.price;
  const saved = (changed: Price[]) => {
    prices.setData(current => [...(current ?? []).filter(p => !changed.some(price => price.model === p.model)), ...changed]
      .sort((a, b) => a.model.localeCompare(b.model)));
    setEditing(undefined);
    setConfirming(false);
    onAddClose();
    published.refresh();
  };
  return <Stack>
    {prices.error && !prices.data && <Banner tone="bad" detail={prices.error.detail}
      action={<Button size="sm" onClick={prices.refresh}>Retry</Button>}>{prices.error.message}</Banner>}
    {source && <Panel title="Published prices">
      <Stack>
        <Text>
          The vendor publishes prices for {offer.map(item => item.price.model).join(", ")}, read on {source.asOf} from <Link href={source.source ?? ""}>its price list</Link>. They apply once you confirm them.
        </Text>
        <Row><Button onClick={() => setConfirming(true)}>Review published prices</Button></Row>
      </Stack>
    </Panel>}
    {(published.data?.withoutPrice.length ?? 0) > 0 && <Text variant="small">
      Unpriced: {published.data?.withoutPrice.map(item => `${item.model} (${item.reason})`).join(" ")}
    </Text>}
    {(prices.data || !prices.error) && <DataTable label="Model prices, USD per million tokens" density="compact" loading={!prices.data}
      columns={[
        { key: "model", label: "Model", sortable: true }, ...rates.map(rate => ({ key: rate.key, label: rate.label, numeric: true, render: (p: Price & { id: string }) => p[rate.key] || "—" })),
        { key: "source", label: "Source", hideBelow: "narrow", render: (p: Price & { id: string }) => p.source ? <Link href={p.source}>{`Published, read ${p.asOf}`}</Link> : "Entered by hand" },
        { key: "edit", label: "Actions", render: (p: Price & { id: string }) => <Button size="sm" onClick={() => setEditing(p)}>Edit</Button> },
      ]}
      rows={(prices.data ?? []).map(p => ({ ...p, id: p.model }))}
      empty="No prices yet. Add a model's rates to cost its recorded tokens." />}
    {(adding || editing) && <PriceDialog price={editing} onClose={() => { setEditing(undefined); onAddClose(); }} onSaved={price => saved([price])} />}
    {confirming && <PublishedDialog offer={offer} onClose={() => setConfirming(false)} onSaved={saved} />}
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
