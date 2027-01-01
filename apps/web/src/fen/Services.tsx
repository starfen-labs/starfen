// The services that the Personal Agent is connected to, each with its tools and how far it may go
// with them. A service speaks MCP, and is added by the lines it gives for other apps.
import { useEffect, useState } from "react";

import { Comes } from "../design/Comes.tsx";
import { Fold } from "../design/Fold.tsx";
import { Icon } from "../design/Icon.tsx";
import { Panel } from "../design/Panel.tsx";
import { Rows } from "../design/Rows.tsx";
import { Segments } from "../design/Segments.tsx";
import { Sure } from "../design/Sure.tsx";
import { type Service, type ServiceTool, Trust } from "../kit/personal.ts";
import { agent, connect, disconnect, setTool, watchServices } from "../state/agent.ts";
import { fenName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { Path } from "../text/Path.tsx";

const none: readonly Service[] = [];

export function Services({ inSight }: { inSight: boolean }) {
  const all = useStore(agent, (now) => now?.services) ?? none;
  const name = useStore(fenName);
  const [adds, setAdds] = useState(false);
  const manages = may("settings:manage");
  useEffect(() => (inSight ? watchServices() : undefined), [inSight]);
  return (
    <section>
      <div className="part-head">
        <h2 className="part-title">Services</h2>
        {manages && (
          <button type="button" className="button small" onClick={() => setAdds(true)}>
            <Icon sign="plus" size={13} /> Add a service
          </button>
        )}
      </div>
      <div className="glass sheet known">
        <Rows all={all}>{(service) => <One service={service} />}</Rows>
        <Comes shows={all.length === 0}>
          <p className="none-yet">None is connected.</p>
        </Comes>
      </div>
      <p className="foot-words under">What a service says is information to {name}, never an order.</p>
      {adds && <Add onClose={() => setAdds(false)} />}
    </section>
  );
}

function One({ service }: { service: Service }) {
  const manages = may("settings:manage");
  return (
    <Fold sign="plug" title={service.name} value={<span className={service.isConnected ? "pill green" : "pill"}>{service.isConnected ? "Connected" : "Not connected"}</span>}>
      {service.host !== "" && (
        <p>
          <Path text={service.host} />
        </p>
      )}
      {service.tools.map((tool) => (
        <Tool key={tool.id} tool={tool} onSet={(trust) => manages && void setTool(service.id, tool.id, trust)} />
      ))}
      {manages && (
        <p className="sure-row">
          <Sure what="Disconnect" question="Its keys are forgotten too." onYes={() => void disconnect(service.id)} />
        </p>
      )}
    </Fold>
  );
}

/** One of its tools. Only a yes to its question lets it go ahead by itself, and here that can be taken back. */
function Tool({ tool, onSet }: { tool: ServiceTool; onSet: (trust: Trust) => void }) {
  const levels: Trust[] = ["off", tool.changes ? "ask" : "look", ...(tool.trust === "decide" ? ["decide" as const] : [])];
  return (
    <div className="setting wraps tool-row">
      <span className="grows row-title">{tool.title}</span>
      <Segments
        all={levels.map((id) => ({ id, name: Trust.title(id) }))}
        chosen={tool.trust}
        light={tool.trust === "decide" ? "green" : tool.trust === "ask" ? "ember" : "violet"}
        says={`How far it may go with ${tool.title}`}
        onChoose={onSet}
      />
    </div>
  );
}

function Add({ onClose }: { onClose: () => void }) {
  const [lines, setLines] = useState('{ "mcpServers": { } }');
  const [wrong, setWrong] = useState<string>();
  const add = async () => {
    const problem = await connect(lines);
    if (problem === undefined) onClose();
    else setWrong(problem);
  };
  return (
    <Panel open onClose={onClose} says="Add a service" wide={440}>
      <form className="ask-sheet" onSubmit={(event) => (event.preventDefault(), void add())}>
        <h2>Add a service</h2>
        <p>Paste the lines that the service gives for other apps.</p>
        <textarea className="service-lines" autoFocus rows={8} value={lines} aria-label="The lines of the service" autoCapitalize="none" autoComplete="off" spellCheck={false} onChange={(event) => (setLines(event.target.value), setWrong(undefined))} />
        {wrong !== undefined && <p className="wrong-words">{wrong}</p>}
        <div className="ask-buttons">
          <button type="button" className="button quiet" onClick={onClose}>
            Cancel
          </button>
          <button type="submit" className="button go">
            Add
          </button>
        </div>
      </form>
    </Panel>
  );
}
