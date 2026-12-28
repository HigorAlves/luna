// The change sets (RFC 0018), over the pipeline and the Jira and GitHub use cases that the routes call.
import { PgChangeSetStore } from "@hardness/adapters/persistence";
import { ChangeSets } from "@hardness/application/changes";
import { PrWrites } from "@hardness/application/github";
import { invalidations } from "@hardness/application/tasks";
import { Planner, Sessions } from "@hardness/application/tickets";
import type { Machine } from "./machine.ts";

export function buildChanges(m: Machine): Pick<Machine, "changes"> {
  const planner = new Planner(m.ticketStores.planner);
  const news = invalidations(m.bus);
  const { github, prDesk } = m;
  const pullWrites = new PrWrites({ github });
  return {
    changes: new ChangeSets({
      store: new PgChangeSetStore(m.db),
      pipeline: m.pipeline,
      jira: m.jira.issues,
      sessions: new Sessions(m.pipeline),
      github: {
        viewer: (repo) => github.viewer(repo),
        defaultBranch: (repo) => github.defaultBranch(repo),
        branchHead: (repo, branch) => github.branchHead(repo, branch),
        lookup: (repo, branch) => prDesk.lookup(repo, branch),
        detail: (repo, number) => prDesk.detail(repo, number),
        openBranch: (input) => prDesk.openBranch(input),
        comment: (repo, number, body) => pullWrites.comment(repo, number, body),
        reply: (repo, number, thread, body) => pullWrites.reply(repo, number, thread, body),
      },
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
