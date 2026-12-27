// The change sets (RFC 0018), over the pipeline and the Jira use cases that the routes call.
import { PgChangeSetStore } from "@hardness/adapters/persistence";
import { ChangeSets } from "@hardness/application/changes";
import { invalidations } from "@hardness/application/tasks";
import { Planner } from "@hardness/application/tickets";
import type { Machine } from "./machine.ts";

export function buildChanges(m: Machine): Pick<Machine, "changes"> {
  const planner = new Planner(m.ticketStores.planner);
  const news = invalidations(m.bus);
  return {
    changes: new ChangeSets({
      store: new PgChangeSetStore(m.db),
      pipeline: m.pipeline,
      jira: m.jira.issues,
      comment: async (taskId, text, once) => {
        // As the machine's other notes on a ticket's page. A person agreed to these words.
        const body = { body: text, author: "machine", name: "Luna", kind: "status" };
        await planner.comment(taskId, body, { key: once, sent: body });
      },
      projectOf: async (id) => {
        const row = (await m.projectDirectory.rows()).find((project) => project.id === id);
        return row ? { repo: typeof row.repo === "string" ? row.repo : null } : null;
      },
      changed: (id) => news.changes(id),
    }),
  };
}
