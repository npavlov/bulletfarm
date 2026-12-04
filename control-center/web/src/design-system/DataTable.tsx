import { useId, useMemo, useState, type ReactNode } from "react";
import styles from "./DataTable.module.css";
import { PixelIcon } from "./PixelIcon";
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
}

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
}

type Sort = { key: string; direction: "ascending" | "descending" } | null;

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
}: DataTableProps<R>) {
  const captionId = useId();
  const [sort, setSort] = useState<Sort>(defaultSort ?? null);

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

  return (
    // Scrolls sideways inside itself, so it must be reachable by keyboard.
    // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
    <div className={styles.wrap} role="region" aria-labelledby={captionId} tabIndex={0}>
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
                {empty}
              </td>
            </tr>
          ) : (
            sorted.map((row) => (
              <tr key={row.id} className={styles.row}>
                {columns.map((column) => (
                  <td key={column.key} className={styles.td} data-numeric={column.numeric || undefined}>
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
}
