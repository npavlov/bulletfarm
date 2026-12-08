/* The Stepper specimen. Invented runs only. */
import { Stack } from "..";
import { Stepper } from "../Stepper";
import type { StepperStep } from "../stepperSteps";
import type { Specimen } from "./specimens";

const awaitingApproval: StepperStep[] = [
  { id: "questions", label: "Questions", state: "done", detail: "2 asked" },
  { id: "design", label: "Design", state: "done", detail: "revision 2" },
  { id: "design_review", label: "Design review", state: "done" },
  { id: "approval", label: "Approval", state: "waiting" },
  { id: "implement", label: "Implement", state: "pending" },
  { id: "test", label: "Test", state: "pending" },
  { id: "integrate", label: "Integrate", state: "pending" },
  { id: "draft", label: "Draft", state: "pending" },
];

const implementing: StepperStep[] = [
  { id: "questions", label: "Questions", state: "skipped", detail: "not requested" },
  { id: "design", label: "Design", state: "done", detail: "revision 1" },
  { id: "design_review", label: "Design review", state: "done" },
  { id: "approval", label: "Approval", state: "skipped", detail: "automatic" },
  { id: "implement", label: "Implement", state: "current", detail: "3/5 units" },
  { id: "test", label: "Test", state: "pending", detail: "1/3 units" },
  { id: "integrate", label: "Integrate", state: "pending" },
  { id: "draft", label: "Draft", state: "pending" },
];

const blocked: StepperStep[] = [
  { id: "questions", label: "Questions", state: "done", detail: "none asked" },
  { id: "implement", label: "Implement", state: "done" },
  { id: "test", label: "Test", state: "blocked", detail: "unit notes failed" },
  { id: "draft", label: "Draft", state: "pending" },
];

const review: StepperStep[] = [
  { id: "lanes", label: "Review lanes", state: "done", detail: "4/4 lanes" },
  { id: "final_review", label: "Final review", state: "failed", detail: "failed" },
  { id: "publish", label: "Publish", state: "pending" },
];

const harvested: StepperStep[] = [
  { id: "plan", label: "Plan", state: "done", detail: "6 scenarios" },
  { id: "exercise", label: "Exercise", state: "done" },
  { id: "report", label: "Report", state: "done", detail: "5 passed, 1 failed" },
];

export const stepperSpecimens: Specimen[] = [
  {
    name: "Stepper",
    note: "A run's lifecycle stages from the server. Each state has a glyph or cell shape and a word as well as its colour; the stage the run is at is aria-current. Regular stacks on a phone; compact is for table rows.",
    render: () => (
      <Stack gap={5}>
        <Stepper label="Stages of run 0413" steps={awaitingApproval} />
        <Stepper label="Stages of run 0415" steps={implementing} />
        <Stepper label="Stages of run 0414" steps={blocked} />
        <Stepper label="Stages of review 0102" steps={review} />
        <Stack gap={2}>
          <Stepper label="Compact stages of run 0413" steps={awaitingApproval} density="compact" />
          <Stepper label="Compact stages of run 0415" steps={implementing} density="compact" />
          <Stepper label="Compact stages of run 0414" steps={blocked} density="compact" />
          <Stepper label="Compact stages of QA 0207" steps={harvested} density="compact" />
        </Stack>
      </Stack>
    ),
  },
];
