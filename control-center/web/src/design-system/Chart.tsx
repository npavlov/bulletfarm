import { useId, useLayoutEffect, useState } from "react";
import styles from "./Chart.module.css";
import { formatCompact, labelStep, niceTicks, truncate } from "./chartScale";
import { formatNumber } from "./internal";
import { VisuallyHidden } from "./VisuallyHidden";

export type ChartKind = "bar" | "line" | "stacked";

export interface ChartSeries {
  /** Shown in the legend, the hover text and the table: "Imperator", "strong". */
  name: string;
  /** One value per category, in category order. Missing, negative or non-finite values count as 0. */
  values: readonly number[];
}

export interface ChartProps {
  /** bar: series side by side per category. stacked: series on top of each other. line: one line per series. */
  kind: ChartKind;
  /** The visible caption, short, in the text face: "Spend by role". */
  title: string;
  /** The x-axis labels, in order: dates, role names. */
  categories: readonly string[];
  /** At most four; they take --bf-chart-1 … --bf-chart-4 in order. More are cut to four. */
  series: readonly ChartSeries[];
  /** What the values count: "tok". Shown in the caption, the hover text and the table. */
  unit?: string;
  /** Formats a value for the hover text and the table. Default: "120,400". The axis always reads compact: "1.2M". */
  format?: (value: number) => string;
  /** Height of the plot. Default "md". */
  height?: "sm" | "md" | "lg";
  /** Heads the table's first column: "Day", "Role". Default "Category". */
  categoryLabel?: string;
  /** Shown instead of the plot when there are no categories or every value is 0. */
  empty?: string;
}

/** The most series a chart shows: there are four series colours. */
const MAX_SERIES = 4;
/** Used where the plot cannot be measured (no ResizeObserver, or no layout as in tests). */
const FALLBACK_BOX: Box = { width: 480, height: 240, em: 12 };
/** A character's width in the axis faces, as a share of the font size: exact for the data face, generous for the text face. */
const CHAR_EM = 0.6;
/** Space between an axis label and the plot. */
const LABEL_GAP = 6;
/** Room on the right so the last marker is not clipped. */
const RIGHT_PAD = 6;
/** Side of a line chart's square marker. */
const MARKER = 8;

interface Box {
  width: number;
  height: number;
  /** The axis font size in pixels, read from --bf-text-xs. */
  em: number;
}

/** The element's real size in pixels, kept current while it resizes. */
function useBox(element: HTMLElement | null): Box {
  const [box, setBox] = useState<Box>(FALLBACK_BOX);
  useLayoutEffect(() => {
    if (!element) return;
    const read = () => {
      const rect = element.getBoundingClientRect();
      const em = parseFloat(getComputedStyle(element).fontSize);
      const next: Box = {
        width: rect.width > 0 ? Math.floor(rect.width) : FALLBACK_BOX.width,
        height: rect.height > 0 ? Math.floor(rect.height) : FALLBACK_BOX.height,
        em: em > 0 ? em : FALLBACK_BOX.em,
      };
      setBox((prev) =>
        prev.width === next.width && prev.height === next.height && prev.em === next.em ? prev : next,
      );
    };
    read();
    if (typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(read);
    observer.observe(element);
    return () => observer.disconnect();
  }, [element]);
  return box;
}

function valueAt(series: ChartSeries, index: number): number {
  const value = series.values[index] ?? 0;
  return Number.isFinite(value) && value > 0 ? value : 0;
}

/** Token spend over time, by role or by model: grouped bars, stacked bars or lines. */
export function Chart({
  kind,
  title,
  categories,
  series,
  unit,
  format = formatNumber,
  height = "md",
  categoryLabel = "Category",
  empty = "Nothing to show yet.",
}: ChartProps) {
  const captionId = useId();
  const [plot, setPlot] = useState<HTMLDivElement | null>(null);
  const box = useBox(plot);

  if (import.meta.env.DEV && series.length > MAX_SERIES) {
    console.error(
      `Chart "${title}": ${series.length} series given, at most ${MAX_SERIES} are shown. Group the rest into one.`,
    );
  }
  const shown = series.slice(0, MAX_SERIES);
  const values = shown.map((s) => categories.map((_, i) => valueAt(s, i)));
  const totals = categories.map((_, i) => values.reduce((sum, row) => sum + (row[i] ?? 0), 0));
  const isEmpty = categories.length === 0 || totals.every((t) => t === 0);
  const withUnit = (value: number) => `${format(value)}${unit ? ` ${unit}` : ""}`;

  return (
    <figure className={styles.chart} aria-labelledby={captionId}>
      <figcaption className={styles.caption} id={captionId}>
        {title}
        {unit ? <span className={styles.unit}> {unit}</span> : null}
      </figcaption>
      {isEmpty ? (
        <div className={styles.empty} data-height={height}>
          {empty}
        </div>
      ) : (
        <>
          <div ref={setPlot} className={styles.plot} data-height={height}>
            <Plot
              kind={kind}
              box={box}
              categories={categories}
              series={shown}
              values={values}
              totals={totals}
              label={(s, i, v) => `${s} · ${categories[i] ?? ""}: ${withUnit(v)}`}
            />
          </div>
          <ul className={styles.legend}>
            {shown.map((s, i) => (
              <li key={i} className={styles.item}>
                <span className={styles.swatch} data-series={i + 1} />
                {s.name}
              </li>
            ))}
          </ul>
          <VisuallyHidden as="div">
            <table aria-labelledby={captionId}>
              <thead>
                <tr>
                  <th scope="col">{categoryLabel}</th>
                  {shown.map((s, i) => (
                    <th key={i} scope="col">
                      {s.name}
                    </th>
                  ))}
                  {kind === "stacked" ? <th scope="col">Total</th> : null}
                </tr>
              </thead>
              <tbody>
                {categories.map((category, c) => (
                  <tr key={c}>
                    <th scope="row">{category}</th>
                    {values.map((row, s) => (
                      <td key={s}>{withUnit(row[c] ?? 0)}</td>
                    ))}
                    {kind === "stacked" ? <td>{withUnit(totals[c] ?? 0)}</td> : null}
                  </tr>
                ))}
              </tbody>
            </table>
          </VisuallyHidden>
        </>
      )}
    </figure>
  );
}

interface PlotProps {
  kind: ChartKind;
  box: Box;
  categories: readonly string[];
  series: readonly ChartSeries[];
  /** values[series][category], already cleaned. */
  values: readonly number[][];
  totals: readonly number[];
  /** The hover text of one value. */
  label: (series: string, category: number, value: number) => string;
}

/** The drawing, at the plot's real pixel size so text keeps its size. Hidden from assistive technology: the table carries the data. */
function Plot({ kind, box, categories, series, values, totals, label }: PlotProps) {
  const { width, height, em } = box;
  const charWidth = em * CHAR_EM;

  const max = kind === "stacked" ? Math.max(...totals) : Math.max(...values.flat());
  const integer = values.every((row) => row.every(Number.isInteger));
  const ticks = niceTicks(max, integer);
  const top = ticks[ticks.length - 1] ?? 1;
  const tickLabels = ticks.map(formatCompact);

  const left = Math.ceil(Math.max(...tickLabels.map((t) => t.length)) * charWidth + LABEL_GAP);
  const plotTop = Math.ceil(em / 2) + 1;
  const plotBottom = height - Math.ceil(em + LABEL_GAP * 2);
  const plotWidth = Math.max(1, width - left - RIGHT_PAD);
  const plotHeight = Math.max(1, plotBottom - plotTop);
  const band = plotWidth / categories.length;
  const y = (value: number) => plotBottom - Math.round((value / top) * plotHeight);
  const bandStart = (i: number) => left + i * band;
  const center = (i: number) => Math.round(bandStart(i) + band / 2);

  const longest = Math.max(...categories.map((c) => c.length)) * charWidth + LABEL_GAP;
  const step = labelStep(longest, band);
  const maxChars = Math.max(1, Math.floor((Math.min(step * band, width) - LABEL_GAP) / charWidth));

  return (
    <svg className={styles.svg} width={width} height={height} viewBox={`0 0 ${width} ${height}`} aria-hidden="true">
      {ticks.map((tick, i) => (
        <g key={tick}>
          <line
            className={i === 0 ? styles.baseline : styles.grid}
            x1={left}
            x2={left + plotWidth}
            y1={y(tick)}
            y2={y(tick)}
          />
          <text className={styles.yLabel} x={left - LABEL_GAP} y={y(tick)} dy="0.35em" textAnchor="end">
            {tickLabels[i]}
          </text>
        </g>
      ))}

      {kind === "bar" &&
        categories.map((_, c) => {
          const barWidth = Math.max(2, Math.floor((band * 0.72) / series.length));
          const x0 = Math.round(bandStart(c) + (band - barWidth * series.length) / 2);
          return series.map((s, i) => {
            const value = values[i]?.[c] ?? 0;
            if (value === 0) return null;
            const yTop = y(value);
            return (
              <rect
                key={`${c}-${i}`}
                className={styles.bar}
                data-series={i + 1}
                x={x0 + i * barWidth}
                y={yTop}
                width={barWidth}
                height={plotBottom - yTop}
              >
                <title>{label(s.name, c, value)}</title>
              </rect>
            );
          });
        })}

      {kind === "stacked" &&
        categories.map((_, c) => {
          const barWidth = Math.max(2, Math.floor(band * 0.6));
          const x = Math.round(bandStart(c) + (band - barWidth) / 2);
          let sum = 0;
          return series.map((s, i) => {
            const value = values[i]?.[c] ?? 0;
            if (value === 0) return null;
            const yBottom = y(sum);
            sum += value;
            const yTop = y(sum);
            return (
              <rect
                key={`${c}-${i}`}
                className={styles.bar}
                data-series={i + 1}
                x={x}
                y={yTop}
                width={barWidth}
                height={yBottom - yTop}
              >
                <title>{label(s.name, c, value)}</title>
              </rect>
            );
          });
        })}

      {kind === "line" &&
        series.map((s, i) => {
          const row = values[i] ?? [];
          const points = row.map((value, c) => `${c === 0 ? "M" : "L"}${center(c)} ${y(value)}`).join(" ");
          return (
            <g key={i} data-series={i + 1}>
              <path className={styles.line} d={points} />
              {row.map((value, c) => (
                <rect
                  key={c}
                  className={styles.marker}
                  x={center(c) - MARKER / 2}
                  y={y(value) - MARKER / 2}
                  width={MARKER}
                  height={MARKER}
                >
                  <title>{label(s.name, c, value)}</title>
                </rect>
              ))}
            </g>
          );
        })}

      {categories.map((category, c) => {
        if (c % step !== 0) return null;
        const text = truncate(category, maxChars);
        const half = (text.length * charWidth) / 2;
        const x = Math.min(Math.max(center(c), half), width - half);
        return (
          <text key={c} className={styles.xLabel} x={x} y={height - LABEL_GAP} textAnchor="middle">
            {text}
          </text>
        );
      })}
    </svg>
  );
}
