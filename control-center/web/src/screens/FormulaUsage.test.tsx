import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { FormulaUsage } from "./FormulaUsage";

afterEach(() => vi.unstubAllGlobals());

const summary = {observations:3,tokens:40,input:30,output:10,cacheRead:0,cacheWrite:0,costMicrousd:null,unpriced:1};
const formulas = [{formula:"pipeline",runs:2,measuredRuns:1,missingTelemetryRuns:1,elapsedSeconds:120,
  unmeasuredElapsedRuns:0,handoffWaitSeconds:12,unmeasuredHandoffs:1,executionSeconds:60,unmeasuredExecutions:1,
  executions:[{runId:"run-1",title:"Build storage",startedAt:"2026-01-01T00:00:00Z"},{runId:"run-2",title:"Retry build",startedAt:"2026-01-02T00:00:00Z"}],usage:summary}];

it("drills into attempts and shows missing telemetry and the first response time", async () => {
  const fetch = vi.fn(async (url: string) => {
    const selected = new URL(url,"http://localhost").searchParams.get("run");
    return Response.json({formulas,unattributed:{...summary,observations:1,tokens:9},cityAgents:{...summary,observations:2,tokens:400},handoffMethod:"Claim to first response; input tokens do not measure rereading.",
      execution:selected ? {runId:selected,formula:"pipeline",title:"Build storage",startedAt:"2026-01-01T00:00:00Z",finishedAt:"2026-01-01T00:02:00Z",
        elapsedSeconds:120,handoffWaitSeconds:12,unmeasuredHandoffs:1,executionSeconds:60,unmeasuredExecutions:1,usage:summary,timing:null,timingReason:"Not worked out yet.",
        agents:[
          {attemptId:"attempt-1",sessionId:"worker",unitId:"storage",role:"backend",harness:"codex",provider:"codex",model:"cheap",effort:"high",tier:"cheap",telemetryStatus:"measured",claimedAt:"",closedAt:"",firstUsageAt:"",lastUsageAt:"",handoffWaitSeconds:5,executionSeconds:30,usage:{...summary,observations:1,tokens:15}},
          {attemptId:"attempt-2",sessionId:"worker",unitId:"storage",role:"backend",harness:"codex",provider:"codex",model:"cheap",tier:"cheap",telemetryStatus:"measured",claimedAt:"",closedAt:"",firstUsageAt:"",lastUsageAt:"",handoffWaitSeconds:7,executionSeconds:30,usage:{...summary,observations:2,tokens:25}},
          {attemptId:"attempt-2",sessionId:"worker",unitId:"storage",role:"backend",harness:"codex",provider:"codex",model:"cheap",tier:"cheap",sessionOverhead:true,telemetryStatus:"measured",claimedAt:"",closedAt:"",firstUsageAt:"",lastUsageAt:"",handoffWaitSeconds:null,executionSeconds:null,usage:{...summary,observations:1,tokens:4}},
          {attemptId:"attempt-silent",sessionId:"worker",unitId:"integrate",role:"integrator",harness:"",provider:"",model:"",tier:"cheap",telemetryStatus:"missing",claimedAt:"",closedAt:"",firstUsageAt:"",lastUsageAt:"",handoffWaitSeconds:null,executionSeconds:null,usage:{...summary,observations:0,tokens:0,costMicrousd:0,unpriced:0}},
        ]} : null});
  });
  vi.stubGlobal("fetch",fetch);
  const user = userEvent.setup();
  render(<FormulaUsage />);
  expect(await screen.findByText("pipeline")).toBeVisible();
  expect(screen.getByText("Unattributed usage: 1 response, 9 tokens, Unpriced.")).toBeVisible();
  expect(screen.getByText(/^City agents, which work for no run .*: 2 responses, 400 tokens, Unpriced\.$/)).toBeVisible();
  expect(screen.getByText("1 run")).toBeVisible();
  expect(screen.getByText("12 s · 1 attempt not measured")).toBeVisible();
  await user.selectOptions(screen.getByLabelText("Formula execution"),"run-1");
  expect(await screen.findByText("attempt-1")).toBeVisible();
  expect(screen.getByText("attempt-2")).toBeVisible();
  expect(screen.getByText("attempt-2 · session overhead")).toBeVisible();
  expect(screen.getByText("Missing")).toBeVisible();
  expect(screen.getByText("Not worked out yet.")).toBeVisible();
  expect(screen.getByRole("columnheader",{name:"Effort"})).toBeVisible();
  expect(screen.getByText("high")).toBeVisible();
  expect(screen.getAllByText("Not recorded")).toHaveLength(2);
  expect(screen.getByRole("link",{name:"run-1"})).toHaveAttribute("href","#/runs/run-1");
  expect(screen.getAllByRole("link",{name:"worker"})[0]).toHaveAttribute("href","#/agents/worker");
  expect(screen.getByText("Claim to first response; input tokens do not measure rereading.")).toBeVisible();
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/usage/report?run=run-1",expect.objectContaining({signal:expect.any(AbortSignal)}));
  await user.click(screen.getByRole("button",{name:"Clear filters"}));
  expect(fetch).toHaveBeenLastCalledWith("/api/v1/usage/report",expect.objectContaining({signal:expect.any(AbortSignal)}));
});

it("names the pack's formulas and crew convoys in words, and a run without a formula as such", async () => {
  const pack = [
    {...formulas[0], formula:"bulletfarm-crew-tested", executions:[{runId:"crew-1",title:"Crew for expens-cnu: security, tested, 1",startedAt:"2026-01-01T00:00:00Z"}]},
    {...formulas[0], formula:"", unmeasuredHandoffs:3, handoffWaitSeconds:0, executions:[{runId:"expens-cnu",title:"claim-status-filter",startedAt:"2026-01-01T00:00:00Z"}]},
  ];
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({formulas:pack,unattributed:{...summary,observations:0,tokens:0},cityAgents:{...summary,observations:0,tokens:0},handoffMethod:"",execution:null})));
  render(<FormulaUsage />);
  expect(await screen.findByText("Specialist crew with Tester")).toBeVisible();
  expect(screen.getByText("No formula recorded")).toBeVisible();
  expect(screen.queryByText("bulletfarm-crew-tested")).toBeNull();
  expect(screen.queryByText("Unknown formula")).toBeNull();
  expect(screen.getByText("3 attempts not measured")).toBeVisible();
  const options = Array.from((screen.getByLabelText("Formula execution") as HTMLSelectElement).options).map(option => option.text);
  expect(options).toEqual(["All formulas", "Security crew 1 of expens-cnu · Specialist crew with Tester", "claim-status-filter · No formula recorded"]);
});

it("lists an active run once across the formulas it ran in, and names each attempt's formula", async () => {
  const run = {runId:"feat-1",title:"Feature: claim filter",startedAt:"2026-01-01T00:00:00Z"};
  const pack = [
    {...formulas[0], formula:"bulletfarm-plan", runs:1, executions:[run]},
    {...formulas[0], formula:"bulletfarm-unit-tested", runs:1, executions:[{...run,startedAt:"2026-01-01T01:00:00Z"}]},
  ];
  const agent = {sessionId:"worker",unitId:"filter",harness:"claude",provider:"claude",model:"cheap",tier:"cheap",telemetryStatus:"measured",
    claimedAt:"",closedAt:"",firstUsageAt:"",lastUsageAt:"",handoffWaitSeconds:5,executionSeconds:30,usage:{...summary,observations:1,tokens:15}};
  vi.stubGlobal("fetch", vi.fn(async (url: string) => Response.json({formulas:pack,unattributed:{...summary,observations:0,tokens:0},cityAgents:{...summary,observations:0,tokens:0},handoffMethod:"",
    execution:url.includes("run=") ? {...run,formula:"",finishedAt:"",elapsedSeconds:null,handoffWaitSeconds:10,unmeasuredHandoffs:0,executionSeconds:60,
      unmeasuredExecutions:0,usage:summary,agents:[
        {...agent,attemptId:"plan-1",role:"architect",formula:"bulletfarm-plan"},
        {...agent,attemptId:"unit-1",role:"security",formula:"bulletfarm-unit-tested"},
      ]} : null})));
  const user = userEvent.setup();
  render(<FormulaUsage />);
  expect(await screen.findByText("Design (Architect)")).toBeVisible();
  const options = Array.from((screen.getByLabelText("Formula execution") as HTMLSelectElement).options).map(option => option.text);
  expect(options).toEqual(["All formulas", "Feature: claim filter · Design (Architect), One unit with Tester"]);
  await user.selectOptions(screen.getByLabelText("Formula execution"),"feat-1");
  const table = await screen.findByRole("table",{name:"Agent attempts in feat-1"});
  expect(table).toHaveTextContent("Design (Architect)");
  expect(table).toHaveTextContent("One unit with Tester");
  expect(screen.getByText("Design (Architect), One unit with Tester")).toBeVisible();
});

it("tells apart two executions of the same spec by their run ids", async () => {
  const pack = [{...formulas[0], formula:"bulletfarm-plan", runs:2, executions:[
    {runId:"expens-cnu",title:"Feature: claim-status-filter",startedAt:"2026-01-01T00:00:00Z"},
    {runId:"expens-k2p",title:"Feature: claim-status-filter",startedAt:"2026-01-02T00:00:00Z"},
  ]}];
  vi.stubGlobal("fetch", vi.fn(async () => Response.json({formulas:pack,unattributed:{...summary,observations:0,tokens:0},cityAgents:{...summary,observations:0,tokens:0},handoffMethod:"",execution:null})));
  render(<FormulaUsage />);
  expect(await screen.findByText("Design (Architect)")).toBeVisible();
  const options = Array.from((screen.getByLabelText("Formula execution") as HTMLSelectElement).options).map(option => option.text);
  expect(options).toEqual(["All formulas", "Feature: claim-status-filter (expens-cnu) · Design (Architect)", "Feature: claim-status-filter (expens-k2p) · Design (Architect)"]);
});
