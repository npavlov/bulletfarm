import { Fragment, useCallback, useEffect, useId, useMemo, useRef, useState, type ReactNode } from "react";
import { Button } from "./Button";
import styles from "./Markdown.module.css";
import { outlineOf, parseMarkdown, plainText, type Block, type Inline, type OutlineHeading } from "./markdownParse";
import { Mono } from "./Mono";
import { PixelIcon } from "./PixelIcon";
import { Link } from "./Link";
import { VisuallyHidden } from "./VisuallyHidden";

/** A fenced code block, as `renderCode` receives it. */
export interface MarkdownCodeBlock {
  /** The fence's language: "sh", "bulletfarm-plan". Empty when none was given. */
  lang: string;
  text: string;
}

export interface MarkdownProps {
  /** The Markdown source: a spec file, with the plan written into it. Raw HTML in it is shown as text. */
  source: string;
  /** Added to every heading level so the document sits under the page's own headings. Default 1: `#` renders as h2. Capped at h6. */
  headingOffset?: number;
  /** Names the document for assistive technology: "Spec: passwordless sign-in". With a label, the root is an article. */
  label?: string;
  /**
   * A table of contents built from the headings. Beside the document and
   * sticky on wide screens (64rem and up), above it and closed on narrow ones;
   * either way it can be opened and closed.
   */
  toc?: boolean;
  /** Long sections get a Collapse button beside their heading. They start expanded. */
  collapsible?: boolean;
  /**
   * Renders a fenced block of a known language as something else, such as a
   * machine-readable plan as `PlanView`. Return undefined to keep the code block.
   */
  renderCode?: (block: MarkdownCodeBlock) => ReactNode | undefined;
}

/** Wide enough for the contents beside the document. Matches Markdown.module.css. */
const WIDE = "(min-width: 64rem)";

/** A section whose blocks serialise past this many characters is long enough to collapse. */
const LONG_SECTION = 1600;

/** What rendering carries from block to block: names for scroll regions must be unique. */
interface Context {
  offset: number;
  idPrefix: string;
  names: Map<string, number>;
  tables: number;
  /** The text of the last heading: names the table under it. */
  heading: string;
  /** The level of the document's highest heading: rank 1 for the type scale. */
  top: number;
  /** Anchors of the document's own headings. */
  anchors: Map<Block, string>;
  renderCode?: MarkdownProps["renderCode"];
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

function renderHeading(block: Extract<Block, { type: "heading" }>, key: number, ctx: Context): ReactNode {
  const level = Math.min(6, Math.max(1, block.level + ctx.offset));
  const Tag = `h${level}` as "h1";
  ctx.heading = plainText(block.children).trim();
  const id = ctx.anchors.get(block);
  return (
    <Tag
      key={key}
      id={id}
      tabIndex={id ? -1 : undefined}
      className={styles.heading}
      data-level={level}
      data-rank={Math.min(4, Math.max(1, block.level - ctx.top + 1))}
    >
      {renderInline(block.children)}
    </Tag>
  );
}

function renderBlocks(blocks: readonly Block[], ctx: Context, tight: boolean): ReactNode[] {
  return blocks.map((block, i) => {
    switch (block.type) {
      case "heading":
        return renderHeading(block, i, ctx);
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
      case "code": {
        const custom = ctx.renderCode?.({ lang: block.lang, text: block.text });
        if (custom !== undefined) return <Fragment key={i}>{custom}</Fragment>;
        return (
          <Mono key={i} variant="block" label={uniqueName(ctx, block.lang || "Code")}>
            {block.text}
          </Mono>
        );
      }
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

/** The document's sections: what comes before the first section heading, then one per section heading. */
interface Section {
  heading?: OutlineHeading;
  blocks: Block[];
  long: boolean;
}

function sectionsOf(blocks: readonly Block[], outline: readonly OutlineHeading[], level: number): Section[] {
  const starts = new Map<Block, OutlineHeading>(outline.filter((h) => h.level === level).map((h) => [h.block, h]));
  const sections: Section[] = [{ blocks: [], long: false }];
  for (const block of blocks) {
    const heading = starts.get(block);
    if (heading) sections.push({ heading, blocks: [], long: false });
    sections[sections.length - 1]?.blocks.push(block);
  }
  for (const section of sections) section.long = section.heading !== undefined && JSON.stringify(section.blocks).length > LONG_SECTION;
  return sections.filter((section) => section.heading || section.blocks.length > 0);
}

/** The section level: the highest heading level, unless that is the document's one title. */
function sectionLevel(blocks: readonly Block[], outline: readonly OutlineHeading[]): number {
  const top = Math.min(...outline.map((h) => h.level));
  const atTop = outline.filter((h) => h.level === top);
  const deeper = outline.filter((h) => h.level > top);
  if (atTop.length === 1 && atTop[0]?.block === blocks[0] && deeper.length > 0) return Math.min(...deeper.map((h) => h.level));
  return top;
}

function prefersOpenContents(): boolean {
  return typeof window.matchMedia === "function" ? window.matchMedia(WIDE).matches : true;
}

/**
 * A spec, a design and the plan written into it, rendered from Markdown. The
 * source is parsed into React elements, never set as HTML: raw HTML shows as
 * text and only http:, https:, mailto:, anchor and relative links are
 * followed. Long documents can have a table of contents and collapsible
 * sections.
 */
export function Markdown({ source, headingOffset = 1, label, toc = false, collapsible = false, renderCode }: MarkdownProps) {
  const reactId = useId();
  const idPrefix = useMemo(() => `md-${reactId.replace(/[^A-Za-z0-9_-]/g, "")}`, [reactId]);
  const blocks = useMemo(() => parseMarkdown(source), [source]);
  const outline = useMemo(() => outlineOf(blocks, idPrefix), [blocks, idPrefix]);
  const sectioned = (toc || collapsible) && outline.length > 0;
  const sections = useMemo(
    () => (sectioned ? sectionsOf(blocks, outline, sectionLevel(blocks, outline)) : []),
    [sectioned, blocks, outline],
  );
  const [collapsed, setCollapsed] = useState<ReadonlySet<string>>(() => new Set());
  const [contentsOpen] = useState(prefersOpenContents);
  const scrollTo = useRef<string>();

  const toggle = useCallback((id: string) => {
    setCollapsed((current) => {
      const next = new Set(current);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }, []);

  const content = useMemo(() => {
    const ctx: Context = {
      offset: headingOffset,
      idPrefix,
      names: new Map(),
      tables: 0,
      heading: "",
      top: outline.length > 0 ? Math.min(...outline.map((h) => h.level)) : 1,
      anchors: new Map(outline.map((h) => [h.block, h.id])),
      renderCode,
    };
    if (!sectioned) return renderBlocks(blocks, ctx, false);
    return sections.map((section, i) => {
      if (!section.heading) return <Fragment key={i}>{renderBlocks(section.blocks, ctx, false)}</Fragment>;
      const { id, text } = section.heading;
      const bodyId = `${id}-body`;
      const isCollapsed = collapsible && section.long && collapsed.has(id);
      const [head, ...rest] = section.blocks;
      return (
        <section key={id} className={styles.section} aria-labelledby={id}>
          <div className={styles.sectionHead}>
            {head ? renderBlocks([head], ctx, false) : null}
            {collapsible && section.long ? (
              <Button size="sm" tone="ghost" aria-expanded={!isCollapsed} aria-controls={bodyId} onClick={() => toggle(id)}>
                {isCollapsed ? "Expand" : "Collapse"}
                <VisuallyHidden> {text}</VisuallyHidden>
              </Button>
            ) : null}
          </div>
          <div id={bodyId} className={styles.sectionBody} hidden={isCollapsed}>
            {renderBlocks(rest, ctx, false)}
          </div>
        </section>
      );
    });
  }, [blocks, headingOffset, idPrefix, outline, sectioned, sections, collapsible, collapsed, toggle, renderCode]);

  // After a contents entry opened a collapsed section, move to its heading once it is shown.
  useEffect(() => {
    const id = scrollTo.current;
    if (!id) return;
    scrollTo.current = undefined;
    const target = document.getElementById(id);
    target?.scrollIntoView?.({ block: "start" });
    target?.focus({ preventScroll: true });
  }, [collapsed]);

  function goTo(id: string) {
    const holder = sections.find((section) => section.blocks.some((block) => outline.find((h) => h.block === block)?.id === id));
    const holderId = holder?.heading?.id;
    if (holderId && collapsed.has(holderId)) {
      scrollTo.current = id;
      toggle(holderId);
      return;
    }
    const target = document.getElementById(id);
    target?.scrollIntoView?.({ block: "start" });
    target?.focus({ preventScroll: true });
  }

  const document_ = label ? (
    <article className={styles.markdown} aria-label={label}>
      {content}
    </article>
  ) : (
    <div className={styles.markdown}>{content}</div>
  );

  if (!toc || outline.length === 0) return document_;

  const top = Math.min(...outline.map((h) => h.level));
  const entries = outline.filter((h) => h.level - top < 3);
  return (
    <div className={styles.layout}>
      <details className={styles.toc} open={contentsOpen || undefined}>
        <summary className={styles.tocSummary}>
          <span className={styles.tocChevron} aria-hidden="true">
            <PixelIcon name="chevron-down" size="sm" color="inherit" />
          </span>
          Contents
        </summary>
        <nav aria-label={label ? `Contents: ${label}` : "Contents"}>
          <ol className={styles.tocList}>
            {entries.map((h) => (
              <li key={h.id} className={styles.tocItem} data-rank={h.level - top + 1}>
                <button type="button" className={styles.tocLink} onClick={() => goTo(h.id)}>
                  {h.text}
                </button>
              </li>
            ))}
          </ol>
        </nav>
      </details>
      {document_}
    </div>
  );
}
