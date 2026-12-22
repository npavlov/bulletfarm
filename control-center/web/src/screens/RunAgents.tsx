import { useEffect, useRef, useState } from "react";
import { isLocalOrigin } from "../api/localOrigin";
import { useResource } from "../api/resource";
import type { components } from "../api/schema";
import {
  Banner, Button, DataTable, Link, Pill, Stack, Text, Timestamp, type DataTableColumn,
} from "../design-system";
import { AgentConsole } from "./AgentConsole";
import { runPath } from "./runApi";
import { runEvents } from "./runFeed";
import { gateStepWord } from "./runWords";
import { agentResultWord, agentRoleWord, sessionWord, settingSourceWords } from "./vocabulary";

type Agent = components["schemas"]["RunAgent"];

/** The agents of one run, those at work first. Read only while the tab is open. */
export function RunAgents({ run }: { run: string }) {
  const { data, error, refresh } = useResource<components["schemas"]["RunAgentList"]>(runPath(run) + "/agents",
    { failure: "Could not read this run's agents.", events: runEvents });
  const local = isLocalOrigin(window.location.hostname);
  const [watched, setWatched] = useState<{ session: string; name: string }>();
  const consoleRef = useRef<HTMLDivElement>(null);
  const session = watched?.session;
  useEffect(() => { if (session) consoleRef.current?.scrollIntoView?.({ block: "nearest" }); }, [session]);
  const agents = data?.agents ?? [];
  const waitingFor = (data?.waitingFor ?? "").replace(/[.\s]+$/, "");
  const running = agents.filter(agent => agent.running).length;
  const columns: DataTableColumn<Agent>[] = [
    { key: "role", label: "Agent", wrap: "narrow", render: agent => agent.running
      ? <Link href={`#/agents/${encodeURIComponent(agent.sessionId)}`}>{agentRoleWord(agent.role)}</Link> : agentRoleWord(agent.role) },
    { key: "unitId", label: "Unit", wrap: "narrow", render: agent => agent.unitId || "—" },
    { key: "step", label: "Step", render: agent => agent.step
      ? `${gateStepWord(agent.step)}${(agent.attempt ?? 1) > 1 ? `, attempt ${agent.attempt}` : ""}` : "—" },
    { key: "state", label: "State", render: agent => {
      const word = agent.running ? sessionWord(agent.state || "active") : agentResultWord(agent.result);
      return <Pill tone={word.tone}>{word.word}</Pill>;
    } },
    { key: "model", label: "Model · effort", hideBelow: "medium", render: agent => {
      if (!agent.model && !agent.effort) return "—";
      const source = settingSourceWords(agent.modelSource, agent.effortSource);
      return <Stack gap={1}>
        <Text as="span">{agent.model || "Unknown model"}</Text>
        <Text as="span" variant="small">{agent.effort ? `${agent.effort} effort` : "Effort unknown"}{source ? ` · ${source}` : ""}</Text>
      </Stack>;
    } },
    { key: "startedAt", label: "Started", hideBelow: "narrow", render: agent => agent.startedAt ? <Timestamp value={agent.startedAt} /> : "—" },
    { key: "lastActiveAt", label: "Last activity", render: agent => {
      const at = agent.lastActiveAt || agent.finishedAt;
      return at ? <Timestamp value={at} /> : "—";
    } },
    ...(local && running > 0 ? [{ key: "watch", label: "Console", render: (agent: Agent) => agent.running
      ? <Button size="sm" disabled={session === agent.sessionId}
          onClick={() => setWatched({ session: agent.sessionId, name: agentRoleWord(agent.role) + (agent.unitId ? `, ${agent.unitId}` : "") })}>
          {session === agent.sessionId ? "Watching" : "Watch"}
        </Button> : null }] : []),
  ];
  if (!data && error) return <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={refresh}>Retry</Button>}>{error.message}</Banner>;
  return <Stack>
    {data && error && <Banner tone="bad" detail={error.detail} action={<Button size="sm" onClick={refresh}>Retry</Button>}>
      Showing the agents as last read. {error.message}
    </Banner>}
    {data && running === 0 && <Text>No agent is running.{waitingFor && waitingFor !== "Nothing" ? ` The run waits for: ${waitingFor}.` : ""}</Text>}
    <DataTable label="Agents of this run" density="compact" loading={!data} rows={agents} columns={columns}
      empty="No agent has worked on this run yet." />
    {watched && <div ref={consoleRef}>
      <AgentConsole key={watched.session} id={watched.session} name={watched.name}
        actions={<Button size="sm" onClick={() => setWatched(undefined)}>Close console</Button>} />
    </div>}
  </Stack>;
}
