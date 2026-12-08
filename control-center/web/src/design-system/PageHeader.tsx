import type { MouseEvent, ReactNode } from "react";
import { Button, type ButtonProps } from "./Button";
import { Link } from "./Link";
import styles from "./PageHeader.module.css";

export interface PageHeaderCrumb {
  label: string;
  /** Left out on the current page, which is the last crumb. */
  href?: string;
}

export interface PageHeaderProps {
  /** Twenty characters or fewer in the display face; any length with `titleFace="text"`. */
  title: string;
  /** The view's actions, on the right. One primary at most. */
  actions?: ReactNode;
  /** Back to the list this resource came from: a ghost button "← Runs". */
  back?: { label: string; href: string; onClick?: (event: MouseEvent<HTMLAnchorElement>) => void };
  /** The navigation trail, beside the back control: Runs / Feature / title. */
  breadcrumb?: readonly PageHeaderCrumb[];
  /** The resource's state after the title, normally a Pill. */
  status?: ReactNode;
  /** One muted line under the title: type, id, source. */
  meta?: ReactNode;
  /** `text` for long resource titles, such as a run's spec name. Default `display`. */
  titleFace?: "display" | "text";
  /** How fresh the page's data is: a Freshness. */
  freshness?: ReactNode;
}

/** The title of a view, with its actions; for a resource also its back control, trail, state and meta line. */
export function PageHeader({ title, actions, back, breadcrumb, status, meta, titleFace = "display", freshness }: PageHeaderProps) {
  const trail = back || (breadcrumb && breadcrumb.length > 0) || freshness;
  return (
    <div className={styles.page}>
      {trail ? (
        <div className={styles.trail}>
          <div className={styles.crumbs}>
            {back ? (
              <Button
                size="sm"
                tone="ghost"
                href={back.href}
                aria-label={`Back to ${back.label}`}
                onClick={back.onClick as unknown as ButtonProps["onClick"]}
              >
                <span aria-hidden="true">←</span> {back.label}
              </Button>
            ) : null}
            {breadcrumb && breadcrumb.length > 0 ? (
              <nav aria-label="Breadcrumb" className={styles.breadcrumb}>
                <ol className={styles.list}>
                  {breadcrumb.map((crumb, index) => {
                    const last = index === breadcrumb.length - 1;
                    return (
                      <li key={`${index}-${crumb.label}`} className={styles.crumb}>
                        {crumb.href && !last ? (
                          <Link href={crumb.href}>{crumb.label}</Link>
                        ) : (
                          <span aria-current={last ? "page" : undefined}>{crumb.label}</span>
                        )}
                      </li>
                    );
                  })}
                </ol>
              </nav>
            ) : null}
          </div>
          {freshness ? <div className={styles.freshness}>{freshness}</div> : null}
        </div>
      ) : null}
      <div className={styles.header}>
        <div className={styles.heading}>
          <h1 className={styles.title} data-face={titleFace}>
            {title}
          </h1>
          {status ?? null}
        </div>
        {actions ? <div className={styles.actions}>{actions}</div> : null}
      </div>
      {meta ? <div className={styles.meta}>{meta}</div> : null}
    </div>
  );
}
