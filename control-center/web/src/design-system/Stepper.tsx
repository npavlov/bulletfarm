import { PixelIcon, type PixelIconName } from "./PixelIcon";
import styles from "./Stepper.module.css";
import { currentStep, stepStateWords, summarizeSteps, type StepState, type StepperStep } from "./stepperSteps";
import { VisuallyHidden } from "./VisuallyHidden";

export interface StepperProps {
  /** What the steps are, for assistive technology: "Run stages". */
  label: string;
  steps: readonly StepperStep[];
  /** regular: every stage with its state word and detail. compact: cells plus the current stage, for table rows. */
  density?: "regular" | "compact";
}

const glyphs: Partial<Record<StepState, PixelIconName>> = {
  done: "check",
  waiting: "alert",
  blocked: "alert",
  failed: "close",
};

function Marker({ state }: { state: StepState }) {
  const glyph = glyphs[state];
  return (
    <span className={styles.marker} aria-hidden="true">
      {glyph ? <PixelIcon name={glyph} size="sm" color="inherit" /> : <span className={styles.pip} />}
    </span>
  );
}

/** A run's lifecycle: each stage in order with its state in words as well as colour and glyph. */
export function Stepper({ label, steps, density = "regular" }: StepperProps) {
  const current = currentStep(steps);
  const compact = density === "compact";
  const list = (
    <ol className={styles.steps} aria-label={label} data-density={density}>
      {steps.map((step) => (
        <li
          key={step.id}
          className={styles.step}
          data-state={step.state}
          aria-current={step === current ? "step" : undefined}
        >
          <Marker state={step.state} />
          {compact ? (
            <VisuallyHidden>
              {step.label}: {stepStateWords[step.state]}
              {step.detail ? `, ${step.detail}` : ""}
            </VisuallyHidden>
          ) : (
            <span className={styles.text}>
              <span className={styles.label}>{step.label}</span>
              <span className={styles.word}>{stepStateWords[step.state]}</span>
              {step.detail ? <span className={styles.detail}>{step.detail}</span> : null}
            </span>
          )}
        </li>
      ))}
    </ol>
  );
  if (!compact) return list;
  return (
    <div className={styles.compact}>
      {list}
      <span className={styles.summary} data-state={current?.state} aria-hidden="true">
        {summarizeSteps(steps)}
      </span>
    </div>
  );
}
