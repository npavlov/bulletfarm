import { Fragment, useId, useMemo, type ReactNode } from "react";
import styles from "./Markdown.module.css";
import { parseMarkdown, plainText, type Block, type Inline } from "./markdownParse";
import { Mono } from "./Mono";
import { PixelIcon } from "./PixelIcon";
import { Link } from "./Link";
import { VisuallyHidden } from "./VisuallyHidden";

export interface MarkdownProps {
  /** The Markdown source: a spec file, with the plan written into it. Raw HTML in it is shown as text. */
  source: string;
  /** Added to every heading level so the document sits under the page's own headings. Default 1: `#` renders as h2. Capped at h6. */
  headingOffset?: number;
  /** Names the document for assistive technology: "Spec: passwordless sign-in". With a label, the root is an article. */
  label?: string;
}

/** What rendering carries from block to block: names for scroll regions must be unique. */
interface Context {
  offset: number;
  idPrefix: string;
  names: Map<string, number>;
  tables: number;
  /** The text of the last heading: names the table under it. */
  heading: string;
}

function uniqueName(ctx: Context, base: string): string {
  const count = (ctx.names.get(base) ?? 0) + 1;
  ctx.names.set(base, count);
  return count === 1 ? base : `${base} ${count}`;
}

function renderInline(nodes: readonly Inline[]): ReactNode[] {
  return nodes.map((node, i) => {
    switch (node.type) {
      case "text":
        return <Fragment key={i}>{node.text}</Fragment>;
      case "code":
        return <Mono key={i}>{node.text}</Mono>;
      case "strong":
        return (
          <strong key={i} className={styles.strong}>
            {renderInline(node.children)}
          </strong>
        );
      case "em":
        return <em key={i}>{renderInline(node.children)}</em>;
      case "link":
        return (
          <Link key={i} href={node.href} external={node.external}>
            {renderInline(node.children)}
          </Link>
        );
    }
  });
}

function renderBlocks(blocks: readonly Block[], ctx: Context, tight: boolean): ReactNode[] {
  return blocks.map((block, i) => {
    switch (block.type) {
      case "heading": {
        const level = Math.min(6, Math.max(1, block.level + ctx.offset));
        const Tag = `h${level}` as "h1";
        ctx.heading = plainText(block.children).trim();
        return (
          <Tag key={i} className={styles.heading} data-level={level}>
            {renderInline(block.children)}
          </Tag>
        );
      }
      case "paragraph":
        return tight ? (
          <span key={i} className={styles.line}>
            {renderInline(block.children)}
          </span>
        ) : (
          <p key={i} className={styles.paragraph}>
            {renderInline(block.children)}
          </p>
        );
      case "code":
        return (
          <Mono key={i} variant="block" label={uniqueName(ctx, block.lang || "Code")}>
            {block.text}
          </Mono>
        );
      case "quote":
        return (
          <blockquote key={i} className={styles.quote}>
            {renderBlocks(block.children, ctx, false)}
          </blockquote>
        );
      case "list": {
        const Tag = block.ordered ? "ol" : "ul";
        const tasks = block.items.every((item) => item.task !== null);
        return (
          <Tag
            key={i}
            className={styles.list}
            data-tight={block.tight}
            data-tasks={tasks || undefined}
            start={block.ordered && block.start !== 1 ? block.start : undefined}
          >
            {block.items.map((item, j) => (
              <li key={j} className={styles.item} data-task={item.task ?? undefined}>
                {item.task ? (
                  <>
                    <span className={styles.box} data-done={item.task === "done"} aria-hidden="true">
                      {item.task === "done" ? <PixelIcon name="check" size="sm" color="inherit" /> : null}
                    </span>
                    <VisuallyHidden>{item.task === "done" ? "done" : "not done"}</VisuallyHidden>{" "}
                  </>
                ) : null}
                <div className={styles.itemBody}>{renderBlocks(item.children, ctx, block.tight)}</div>
              </li>
            ))}
          </Tag>
        );
      }
      case "table": {
        ctx.tables += 1;
        const captionId = `${ctx.idPrefix}-table-${ctx.tables}`;
        const name = uniqueName(ctx, ctx.heading ? `Table: ${ctx.heading}` : "Table");
        return (
          // Scrolls sideways inside itself, so it must be reachable by keyboard.
          // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
          <div key={i} className={styles.tableWrap} role="region" aria-labelledby={captionId} tabIndex={0}>
            <table className={styles.table}>
              <caption>
                <VisuallyHidden id={captionId}>{name}</VisuallyHidden>
              </caption>
              <thead>
                <tr>
                  {block.head.map((cell, k) => (
                    <th key={k} scope="col" className={styles.th} data-align={block.align[k] ?? undefined}>
                      {renderInline(cell)}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {block.rows.map((row, r) => (
                  <tr key={r}>
                    {row.map((cell, k) => (
                      <td key={k} className={styles.td} data-align={block.align[k] ?? undefined}>
                        {renderInline(cell)}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        );
      }
      case "rule":
        return <hr key={i} className={styles.rule} />;
    }
  });
}

/**
 * A spec and the plan written into it, rendered from Markdown. The source is
 * parsed into React elements, never set as HTML: raw HTML shows as text and
 * only http:, https:, mailto:, anchor and relative links are followed.
 */
export function Markdown({ source, headingOffset = 1, label }: MarkdownProps) {
  const idPrefix = useId();
  const blocks = useMemo(() => parseMarkdown(source), [source]);
  const content = useMemo(
    () => renderBlocks(blocks, { offset: headingOffset, idPrefix, names: new Map(), tables: 0, heading: "" }, false),
    [blocks, headingOffset, idPrefix],
  );
  return label ? (
    <article className={styles.markdown} aria-label={label}>
      {content}
    </article>
  ) : (
    <div className={styles.markdown}>{content}</div>
  );
}
