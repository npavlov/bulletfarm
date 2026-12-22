import { useId, useMemo, useState, type MouseEvent, type ReactNode } from "react";
import styles from "./DataTable.module.css";
import { PixelIcon } from "./PixelIcon";
import { useScrollHint } from "./internal";
import { Skeleton } from "./Skeleton";
import { VisuallyHidden } from "./VisuallyHidden";

export interface DataTableColumn<R> {
  key: string;
  label: string;
  /** Right-aligned, in the data face. */
  numeric?: boolean;
  sortable?: boolean;
  /** The cell. Default: the row's field named `key`. */
  render?: (row: R) => ReactNode;
  /** What to sort by. Default: the row's field named `key`. */
  sortValue?: (row: R) => string | number;
  /** `narrow`: hidden below 40rem, for columns a phone can do without. `medium`: hidden up to 64rem, for the least needed column of a wide table. */
  hideBelow?: "narrow" | "medium";
  /** Cell alignment. Default: start, or end for numeric columns. */
  align?: "start" | "end";
  /**
   * Prose that wraps: a message or a suggested fix. The column takes the width the
   * other (single-line) columns leave, at least `--bf-column-sm`, at most `--bf-measure`,
   * so a long message cannot push the columns after it out of view.
   * `narrow`: a name or a short phrase in a table with many columns: it wraps too, down to
   * `--bf-column-xs`, and stays centred in its row.
   */
  wrap?: boolean | "narrow";
}

export type DataTableSort = { key: string; direction: "ascending" | "descending" } | null;

export interface DataTableProps<R extends { id: string }> {
  /** Names the table for assistive technology: "Units of run 0413". */
  label: string;
  columns: readonly DataTableColumn<R>[];
  rows: readonly R[];
  density?: "regular" | "compact";
  /** Shown when there are no rows: what will appear here. */
  empty?: string;
  /** Sorted by this column at first. */
  defaultSort?: { key: string; direction: "ascending" | "descending" };
  /** Controlled sort, for a sort kept in the URL. `null` keeps the rows' own order. */
  sort?: DataTableSort;
  onSortChange?: (sort: DataTableSort) => void;
  /** Above the table, normally a FilterBar. */
  toolbar?: ReactNode;
  /** First load: a table-shaped Skeleton instead of rows. */
  loading?: boolean;
  /** With `empty`: one action, such as "Clear filters". */
  emptyAction?: ReactNode;
  /**
   * Where a row goes when clicked outside its own controls. The keyboard target stays
   * a Link in one of its cells: give the row's title column a Link to the same place.
   */
  rowHref?: (row: R) => string;
}

type Sort = DataTableSort;

/** A click that a control inside the row handles itself. */
function onControl(event: MouseEvent<HTMLElement>): boolean {
  const target = event.target as Element | null;
  const hit = target?.closest?.("a, button, input, select, textarea, label, [role='menu'], [tabindex]");
  return Boolean(hit && event.currentTarget.contains(hit));
}

function field<R>(row: R, key: string): unknown {
  return (row as Record<string, unknown>)[key];
}

function compare(a: unknown, b: unknown): number {
  if (typeof a === "number" && typeof b === "number") return a - b;
  return String(a ?? "").localeCompare(String(b ?? ""), "en", { numeric: true });
}

/** Rows of comparable things. Scrolls sideways inside itself on a narrow screen. */
export function DataTable<R extends { id: string }>({
  label,
  columns,
  rows,
  density = "regular",
  empty = "Nothing here yet.",
  defaultSort,
  sort: controlledSort,
  onSortChange,
  toolbar,
  loading = false,
  emptyAction,
  rowHref,
}: DataTableProps<R>) {
  const captionId = useId();
  const wrapRef = useScrollHint<HTMLDivElement>();
  const [ownSort, setOwnSort] = useState<Sort>(defaultSort ?? null);
  const sort = controlledSort === undefined ? ownSort : controlledSort;
  function setSort(next: (current: Sort) => Sort) {
    const value = next(sort);
    if (controlledSort === undefined) setOwnSort(value);
    onSortChange?.(value);
  }

  const sorted = useMemo(() => {
    if (!sort) return rows;
    const column = columns.find((c) => c.key === sort.key);
    if (!column) return rows;
    const value = column.sortValue ?? ((row: R) => field(row, column.key) as string | number);
    const sign = sort.direction === "ascending" ? 1 : -1;
    return [...rows].sort((a, b) => sign * compare(value(a), value(b)));
  }, [rows, columns, sort]);

  function toggle(key: string) {
    setSort((current) =>
      current?.key === key && current.direction === "ascending"
        ? { key, direction: "descending" }
        : { key, direction: "ascending" },
    );
  }

  if (loading) {
    const shown = columns.filter((column) => !column.hideBelow).length;
    return (
      <div className={styles.frame}>
        {toolbar}
        <Skeleton variant="table" label={`Loading ${label}`} rows={8} columns={Math.max(2, Math.min(shown, 6))} />
      </div>
    );
  }

  const table = (
    // Scrolls sideways inside itself, so it must be reachable by keyboard.
    // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
    <div ref={wrapRef} className={styles.wrap} role="region" aria-labelledby={captionId} tabIndex={0}>
      <table className={styles.table} data-density={density}>
        <caption>
          <VisuallyHidden id={captionId}>{label}</VisuallyHidden>
        </caption>
        <thead>
          <tr>
            {columns.map((column) => {
              const sorted = sort?.key === column.key ? sort.direction : undefined;
              return (
                <th
                  key={column.key}
                  scope="col"
                  className={styles.th}
                  data-numeric={column.numeric || undefined}
                  data-align={column.align}
                  data-hide={column.hideBelow}
                  data-wrap={column.wrap || undefined}
                  aria-sort={column.sortable ? (sorted ?? "none") : undefined}
                >
                  {column.sortable ? (
                    <button
                      type="button"
                      className={styles.sort}
                      data-sorted={Boolean(sorted)}
                      onClick={() => toggle(column.key)}
                    >
                      {column.label}
                      <span className={styles.arrow}>
                        <PixelIcon name={sorted === "descending" ? "sort-down" : "sort-up"} size="sm" color="inherit" />
                      </span>
                    </button>
                  ) : (
                    column.label
                  )}
                </th>
              );
            })}
          </tr>
        </thead>
        <tbody>
          {sorted.length === 0 ? (
            <tr>
              <td className={`${styles.td} ${styles.empty}`} colSpan={columns.length}>
                <span className={styles.emptyBody}>
                  {empty}
                  {emptyAction ?? null}
                </span>
              </td>
            </tr>
          ) : (
            sorted.map((row) => (
              // The row is a mouse convenience; its title link is the keyboard target.
              <tr
                key={row.id}
                className={styles.row}
                data-href={rowHref ? "true" : undefined}
                onClick={
                  rowHref
                    ? (event) => {
                        if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || onControl(event)) return;
                        window.location.assign(rowHref(row));
                      }
                    : undefined
                }
              >
                {columns.map((column) => (
                  <td
                    key={column.key}
                    className={styles.td}
                    data-numeric={column.numeric || undefined}
                    data-align={column.align}
                    data-hide={column.hideBelow}
                    data-wrap={column.wrap || undefined}
                  >
                    {column.render ? column.render(row) : (field(row, column.key) as ReactNode)}
                  </td>
                ))}
              </tr>
            ))
          )}
        </tbody>
      </table>
    </div>
  );
  if (!toolbar) return table;
  return (
    <div className={styles.frame}>
      {toolbar}
      {table}
    </div>
  );
}
