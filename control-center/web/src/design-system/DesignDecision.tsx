import { useId, type ReactNode } from "react";
import { Disclosure } from "./Disclosure";
import styles from "./DesignDecision.module.css";
import { Markdown } from "./Markdown";
import { Pill } from "./Pill";
import { PixelIcon } from "./PixelIcon";
import { PlanView, type PlanViewProps } from "./PlanView";
import type { StateTone } from "./types";

export interface DesignDecisionReview {
  /** The verdict in words: "Passed", "Returned". */
  verdict: string;
  tone: StateTone;
  /** Which revision the verdict covers: "Covers this revision · fb050c59". */
  scope?: string;
  /** The reviewer's and plan checker's summary, Markdown. */
  summary?: string;
}

export interface DesignDecisionReturned {
  /** "Findings returned on revision 1". */
  title: string;
  /** The findings or the person's note, Markdown. */
  body: string;
}

export interface DesignDecisionRevision {
  /** "Revision 2". Twenty characters or fewer. */
  title: string;
  /** The design's own account of what changed, Markdown. */
  changes?: string;
  /** A muted line under it, such as why no line-by-line comparison is shown. */
  note?: string;
}

export interface DesignDecisionProps {
  /** What the change does: the design's summary section, Markdown. */
  summary?: string;
  /** The design's open questions as written, Markdown. Called out above everything else. */
  openQuestions?: string;
  /** How many open questions the design records. 0: it says it has none. */
  openQuestionCount: number;
  /** The independent design review. */
  review?: DesignDecisionReview;
  /** Findings or a note that sent an earlier revision back. Closed until opened. */
  returned?: DesignDecisionReturned;
  /** Shown when this is not the first revision. */
  revision?: DesignDecisionRevision;
  /** The work plan, shown as a summary: units, specialists, Testers, paths, criteria, budget. */
  plan?: PlanViewProps;
  /** Shown in place of the plan when it could not be read: a Banner. */
  planProblem?: ReactNode;
  /**
   * The design has been approved: the open questions are a record of what was
   * open, no longer something to read before approving. Default false.
   */
  approved?: boolean;
}

function Part({ title, children }: { title: string; children: ReactNode }) {
  const id = useId();
  return (
    <section className={styles.part} aria-labelledby={id}>
      <h3 id={id} className={styles.title}>
        {title}
      </h3>
      {children}
    </section>
  );
}

/**
 * What a person needs before approving an architect's design: its open
 * questions first, then what the change does, the independent review, what
 * changed since the last revision and the plan in brief. The document itself
 * follows it on the page.
 */
export function DesignDecision({
  summary,
  openQuestions,
  openQuestionCount,
  review,
  returned,
  revision,
  plan,
  planProblem,
  approved = false,
}: DesignDecisionProps) {
  const questionsId = useId();
  return (
    <div className={styles.decision}>
      {openQuestionCount > 0 && openQuestions ? (
        <section className={styles.questions} aria-labelledby={questionsId}>
          <h3 id={questionsId} className={styles.questionsHead}>
            <PixelIcon name="alert" size="sm" color="inherit" />
            Open questions ({openQuestionCount})
          </h3>
          <div className={styles.questionsBody}>
            <p className={styles.lead}>
              {approved
                ? `The design was approved with ${openQuestionCount === 1 ? "this question" : "these questions"} from the Architect open.`
                : `The Architect left ${openQuestionCount === 1 ? "this question" : "these questions"} for you. Read ${openQuestionCount === 1 ? "it" : "them"} before you approve: approval asks you to confirm.`}
            </p>
            <Markdown source={openQuestions} headingOffset={3} />
          </div>
        </section>
      ) : (
        <p className={styles.none}>
          <PixelIcon name="check" size="sm" color="inherit" /> The design records no open questions.
        </p>
      )}

      {summary ? (
        <Part title="What changes">
          <Markdown source={summary} headingOffset={3} />
        </Part>
      ) : null}

      {review || returned ? (
        <Part title="Independent review">
          {review ? (
            <div className={styles.verdict}>
              <Pill tone={review.tone}>{review.verdict}</Pill>
              {review.scope ? <span className={styles.scope}>{review.scope}</span> : null}
            </div>
          ) : null}
          {review?.summary ? <Markdown source={review.summary} headingOffset={3} /> : null}
          {returned ? (
            <Disclosure summary={returned.title}>
              <Markdown source={returned.body} headingOffset={3} />
            </Disclosure>
          ) : null}
        </Part>
      ) : null}

      {revision ? (
        <Part title={revision.title}>
          {revision.changes ? <Markdown source={revision.changes} headingOffset={3} /> : null}
          {revision.note ? <p className={styles.note}>{revision.note}</p> : null}
        </Part>
      ) : null}

      {planProblem ?? (plan ? <PlanView {...plan} density="summary" /> : null)}
    </div>
  );
}
