import { useState } from "react";
import {
  Button, Dialog, ErrorBoundary, Grid, PageHeader, RunTypeCard, Stack, TabPanel, Tabs, Text,
} from "../design-system";
import { navigate, replaceRoute } from "../routes";
import { automationsTabLabels, type AutomationsTab } from "./areaTabs";
import { AutomationRules, type RulesDialog } from "./AutomationRules";
import { AutomationSchedule } from "./AutomationSchedule";
import { usePageFreshness } from "./pageFreshness";
import { ReviewHistory } from "./ReviewHistory";

const tabs: readonly { id: AutomationsTab; label: string }[] = [
  { id: "rules", label: "Rules" },
  { id: "history", label: "History" },
  { id: "schedule", label: "Schedule" },
];

/** Reads an automations path ("automations/new/qa") into its tab and the dialog it opens. */
function automationsView(path: string): { tab: AutomationsTab; dialog?: "pick" | RulesDialog } {
  const rest = path.replace(/^automations\/?/, "");
  if (rest === "history") return { tab: "history" };
  if (rest === "schedule") return { tab: "schedule" };
  if (rest === "new") return { tab: "rules", dialog: "pick" };
  if (rest === "new/code-review") return { tab: "rules", dialog: "new-review" };
  if (rest === "new/qa") return { tab: "rules", dialog: "new-qa" };
  return { tab: "rules" };
}

// Whether the open dialog was reached from inside the app: closing it then goes Back,
// so the history does not grow; from a bookmark it replaces the address with Rules.
let openedInApp = false;

function closeDialog() {
  if (openedInApp) {
    openedInApp = false;
    window.history.back();
  } else {
    replaceRoute("automations/rules");
  }
}

function openNew() {
  openedInApp = true;
  navigate("automations/new");
}

/** The New automation type picker: two illustrated cards, then Continue into the chosen wizard. */
function AutomationTypePicker() {
  const [choice, setChoice] = useState<"review" | "qa">();
  return <Dialog open size="lg" title="New automation" onClose={closeDialog}
    actions={<>
      <Button onClick={closeDialog}>Cancel</Button>
      <Button tone="primary" disabled={!choice} onClick={() => replaceRoute(choice === "qa" ? "automations/new/qa" : "automations/new/code-review")}>Continue</Button>
    </>}>
    <Stack>
      <Text variant="muted">An automation is a rule that runs on its own. Choose what it does; the next steps set its repository and schedule.</Text>
      <Grid min="sm">
        <RunTypeCard kind="review" selected={choice === "review"} onSelect={() => setChoice("review")}
          description="Reviews eligible pull and merge requests with specialist reviewers."
          trigger="A new or updated PR/MR that matches the rule's filters."
          result="Verified findings, posted to the forge or recorded only." />
        <RunTypeCard kind="qa" selected={choice === "qa"} onSelect={() => setChoice("qa")}
          description="Tests the finished feature hands-on against its spec."
          trigger="A draft PR/MR becomes ready for review."
          result="A QA report on a new AI Manual QA run." />
      </Grid>
    </Stack>
  </Dialog>;
}

/** Automations: Rules, History and Schedule, each at its own address, with New automation in the header. */
export function Automations({ path, query }: { path: string; query: string }) {
  const { tab, dialog } = automationsView(path);
  const { freshness, Provider, report } = usePageFreshness();
  const panelId = (id: AutomationsTab) => `automations-${id}-panel`;
  return <Stack gap={5}>
    <PageHeader title="Automations" freshness={freshness}
      actions={<Button tone="primary" icon="plus" onClick={openNew}>New automation</Button>} />
    <Tabs label="Automation views" value={tab} items={tabs} panelId={panelId}
      onChange={next => navigate("automations/" + next)} />
    <TabPanel id={panelId(tab)}>
      <Provider value={report}>
        <ErrorBoundary view={automationsTabLabels[tab]} resetKey={tab}>
          {tab === "rules" && <AutomationRules query={query} onNew={openNew}
            dialog={dialog === "new-review" || dialog === "new-qa" ? dialog : undefined} onCloseDialog={closeDialog} />}
          {tab === "history" && <ReviewHistory query={query} />}
          {tab === "schedule" && <AutomationSchedule query={query} />}
        </ErrorBoundary>
      </Provider>
    </TabPanel>
    {dialog === "pick" && <AutomationTypePicker />}
  </Stack>;
}
