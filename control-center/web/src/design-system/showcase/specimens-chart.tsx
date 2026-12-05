/* The Chart specimen. Invented data only. */
import { Stack } from "..";
import { Chart } from "../Chart";
import type { Specimen } from "./specimens";

const roles = ["Architect", "Hands", "Code Review", "QA"];
const week = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const fortnight = Array.from({ length: 14 }, (_, i) => `Nov ${i + 17}`);

export const chartSpecimens: Specimen[] = [
  {
    name: "Chart",
    note: "Bar, stacked and line, up to four series in the chart colours. Drawn at its real width; the legend names the series and a hidden table carries the data. Empty when every value is 0.",
    render: () => (
      <Stack gap={5}>
        <Chart
          kind="bar"
          title="Spend by role, this week"
          categories={roles}
          series={[{ name: "Tokens", values: [612400, 2148900, 388150, 96300] }]}
          unit="tok"
          categoryLabel="Role"
          height="sm"
        />
        <Chart
          kind="stacked"
          title="Spend by model tier, last 7 days"
          categories={week}
          series={[
            { name: "strong", values: [182000, 96400, 240100, 120400, 155800, 0, 31200] },
            { name: "standard", values: [88200, 140300, 102000, 98700, 176500, 12400, 0] },
            { name: "cheap", values: [402100, 388900, 510200, 296400, 451000, 40800, 22100] },
          ]}
          unit="tok"
          categoryLabel="Day"
        />
        <Chart
          kind="line"
          title="Daily spend, last 14 days"
          categories={fortnight}
          series={[
            {
              name: "All roles",
              values: [
                812000, 940500, 1204880, 688100, 402300, 120400, 96000, 1033400, 1388200, 1102900, 990400,
                1480100, 310200, 205600,
              ],
            },
          ]}
          unit="tok"
          categoryLabel="Day"
        />
        <Chart
          kind="bar"
          title="Spend by role, today"
          categories={roles}
          series={[{ name: "Tokens", values: [0, 0, 0, 0] }]}
          unit="tok"
          height="sm"
          empty="No tokens spent today. Dispatch a spec to start a run."
        />
      </Stack>
    ),
  },
];
